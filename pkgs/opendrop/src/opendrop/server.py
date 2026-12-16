"""
OpenDrop: an open source AirDrop implementation
Copyright (C) 2018  Milan Stute
Copyright (C) 2018  Alexander Heinrich

This program is free software: you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation, either version 3 of the License, or
(at your option) any later version.

This program is distributed in the hope that it will be useful,
but WITHOUT ANY WARRANTY; without even the implied warranty of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
GNU General Public License for more details.

You should have received a copy of the GNU General Public License
along with this program.  If not, see <https://www.gnu.org/licenses/>.
"""
import io
import json
import logging
import os
import platform
import plistlib
import select
import shutil
import socket
import subprocess
import sys
import tempfile
import time
from http.server import BaseHTTPRequestHandler, HTTPServer

import libarchive
import libarchive.extract
import libarchive.read
from zeroconf import IPVersion, ServiceInfo, Zeroconf

from .util import AirDropUtil

logger = logging.getLogger(__name__)

# Upper bounds for data sent by untrusted peers
MAX_PLIST_SIZE = 1024 * 1024
MAX_CHUNK_SIZE = 16 * 1024 * 1024
MAX_ARCHIVE_ENTRIES = 10000
# Seconds a peer may stall before we drop it (the server handles one request at a time)
REQUEST_TIMEOUT = 30
# Seconds an accepted /Ask stays valid for the following /Upload
ACCEPT_TTL = 60
# Seconds to wait for the user to answer the accept prompt
PROMPT_TIMEOUT = 60

EXTRACT_FLAGS = (
    libarchive.extract.EXTRACT_SECURE_NODOTDOT
    | libarchive.extract.EXTRACT_SECURE_SYMLINKS
    | libarchive.extract.EXTRACT_NO_OVERWRITE
)


class UploadError(Exception):
    pass


class AirDropServer:
    """
    Announces an HTTPS AirDrop server in the local network via mDNS.
    """

    def __init__(self, config):
        self.config = config

        # Use IPv6
        self.serveraddress = ("::", self.config.port)
        self.ServerClass = HTTPServerV6
        self.ServerClass.allow_reuse_address = False

        self.ip_addr = AirDropUtil.get_ip_for_interface(
            self.config.interface, ipv6=True
        )
        if self.ip_addr is None:
            if self.config.interface == "awdl0":
                raise RuntimeError(
                    f"Interface {self.config.interface} does not have an IPv6 address. Make sure that `owl` is running."
                )
            else:
                raise RuntimeError(
                    f"Interface {self.config.interface} does not have an IPv6 address"
                )

        self.Handler = AirDropServerHandler
        self.Handler.config = self.config

        self.zeroconf = Zeroconf(
            interfaces=[str(self.ip_addr)],
            ip_version=IPVersion.V6Only,
            apple_p2p=platform.system() == "Darwin",
        )

        self.http_server = self._init_server()
        self.service_info = self._init_service()

    def _init_service(self):
        properties = self.get_properties()
        server = self.config.host_name + ".local."
        service_name = self.config.service_id + "._airdrop._tcp.local."
        info = ServiceInfo(
            "_airdrop._tcp.local.",
            service_name,
            port=self.config.port,
            properties=properties,
            server=server,
            addresses=[self.ip_addr.packed],
        )
        return info

    def start_service(self):
        logger.info(
            f"Announcing service: host {self.config.host_name}, address {self.ip_addr}, port {self.config.port}"
        )
        self.zeroconf.register_service(self.service_info)

    def _init_server(self):
        server_args = dict(
            interface=self.config.interface,
            ssl_context=self.config.get_ssl_context(),
        )
        try:
            httpd = self.ServerClass(self.serveraddress, self.Handler, **server_args)
        except OSError:
            # Address in use. Change port
            self.config.port = self.config.port + 1
            self.serveraddress = (self.serveraddress[0], self.config.port)
            httpd = self.ServerClass(self.serveraddress, self.Handler, **server_args)

        # Adapt socket for awdl0
        if self.config.interface == "awdl0" and platform.system() == "Darwin":
            httpd.socket.setsockopt(socket.SOL_SOCKET, 0x1104, 1)

        return httpd

    def start_server(self):
        logger.info("Starting HTTPS server")
        self.http_server.serve_forever()

    def stop(self):
        self.zeroconf.unregister_all_services()
        self.http_server.shutdown()

    def get_properties(self):
        properties = {b"flags": str(self.config.flags).encode("utf-8")}
        return properties


class HTTPServerV6(HTTPServer):
    address_family = socket.AF_INET6

    def __init__(self, server_address, handler, interface=None, ssl_context=None):
        self.interface = interface
        self.ssl_context = ssl_context
        super().__init__(server_address, handler)

    def server_bind(self):
        # Only accept connections on the AirDrop interface, not on every interface ("::")
        if self.interface is not None and hasattr(socket, "SO_BINDTODEVICE"):
            self.socket.setsockopt(
                socket.SOL_SOCKET, socket.SO_BINDTODEVICE, self.interface.encode()
            )
        super().server_bind()

    def get_request(self):
        # Do the TLS handshake per connection with a timeout, so a peer that
        # connects and stalls cannot block the (single-threaded) accept loop
        sock, addr = self.socket.accept()
        sock.settimeout(REQUEST_TIMEOUT)
        try:
            return self.ssl_context.wrap_socket(sock, server_side=True), addr
        except OSError:
            sock.close()
            raise


class AirDropServerHandler(BaseHTTPRequestHandler):
    """
    Server which responds to AirDrop HTTP POST requests
    """

    protocol_version = "HTTP/1.1"
    config = None
    timeout = REQUEST_TIMEOUT
    # peer IP -> time until which an accepted /Ask permits an /Upload
    accepted = {}

    def _set_response(self, content_length):
        """
        Setting the default values for a successful response
        """
        self.send_response(200)
        self.send_header("Content-Length", content_length)
        self.end_headers()

    def do_HEAD(self):
        """
        Answer head requests
        """
        self.send_response(200)
        self.send_header("Content-type", "text/html")
        self.end_headers()

    def do_GET(self):
        """
        Answer get requests
        """
        logger.debug(f"GET request at {self.path}")
        body = "\n".encode("utf-8")
        self._set_response(len(body))
        self.wfile.write(body)

    def _send_empty(self, status):
        self.send_response(status)
        self.send_header("Content-Length", 0)
        self.send_header("Connection", "close")
        self.end_headers()

    def _read_body(self):
        """
        Read a size-limited request body, or answer with an error and return None
        """
        try:
            content_length = int(self.headers.get("Content-Length", ""))
        except ValueError:
            content_length = -1
        if not 0 <= content_length <= MAX_PLIST_SIZE:
            logger.warning(f"Rejecting request body of length {content_length}")
            self._send_empty(413)  # Content Too Large
            return None
        return self.rfile.read(content_length)

    def _confirm(self, sender, items):
        """
        Ask the local user whether to accept a transfer: a zenity dialog in a graphical
        session, else a terminal prompt, else decline
        """
        if self.config.auto_accept:
            return True
        zenity = shutil.which("zenity")
        if zenity and (os.environ.get("WAYLAND_DISPLAY") or os.environ.get("DISPLAY")):
            text = f"{sender} wants to send you:\n\n" + "\n".join(items)
            result = subprocess.run(
                [
                    zenity,
                    "--question",
                    "--title=AirDrop",
                    f"--text={text}",
                    "--no-markup",  # names come from the peer
                    "--ok-label=Accept",
                    "--cancel-label=Decline",
                    f"--timeout={PROMPT_TIMEOUT}",
                ],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                check=False,
            )
            return result.returncode == 0
        if not sys.stdin.isatty():
            logger.warning("Declining transfer: no terminal to confirm (see --auto-accept)")
            return False
        print(f"\n{sender} wants to send you:", file=sys.stderr)
        for item in items:
            print(f"  {item}", file=sys.stderr)
        print(f"Accept? [y/N] ({PROMPT_TIMEOUT}s) ", end="", file=sys.stderr, flush=True)
        ready, _, _ = select.select([sys.stdin], [], [], PROMPT_TIMEOUT)
        if not ready:
            print("timed out", file=sys.stderr)
            return False
        return sys.stdin.readline().strip().lower() in ("y", "yes")

    def handle_discover(self):
        post_data = self._read_body()
        if post_data is None:
            return

        AirDropUtil.write_debug(
            self.config, post_data, "receive_discover_request.plist"
        )

        # sample media capabilities as recorded from macOS 10.13.3
        media_capabilities = {
            "Version": 1,
            # don't advertise any codec/container support so we receive legacy file formats (JPEG instead of HEIF, etc.)
            # 'Codecs': {
            #     'hvc1': {
            #         'Profiles': {
            #             'VTPerProfileSupport': {
            #                 '1': {'VTMaxPlaybackLevel': 120},
            #                 '2': {'VTMaxPlaybackLevel': 120},
            #                 '3': {}
            #             },
            #             'VTSupportedProfiles': [1, 2, 3]
            #         }
            #     }
            # },
            # 'ContainerFormats': {
            #     'public.heif-standard': {
            #         'HeifSubtypes': ['public.avci', 'public.heic', 'public.heif']
            #     }
            # },
            # 'Vendor': {
            #     'com.apple': {
            #         'OSVersion': [10, 13, 3],
            #         'OSBuildVersion': '17D102',
            #         'LivePhotoFormatVersion': '1'
            #     }
            # }
        }
        media_capabilities_json = json.JSONEncoder().encode(media_capabilities)
        media_capabilities_binary = media_capabilities_json.encode("utf-8")
        discover_answer = {
            "ReceiverMediaCapabilities": media_capabilities_binary,
            "ReceiverComputerName": self.config.computer_name,
            "ReceiverModelName": self.config.computer_model,
        }
        if self.config.record_data:
            discover_answer["ReceiverRecordData"] = self.config.record_data

        discover_answer_binary = plistlib.dumps(
            discover_answer, fmt=plistlib.FMT_BINARY  # pylint: disable=no-member
        )

        AirDropUtil.write_debug(
            self.config, discover_answer_binary, "receive_discover_response.plist"
        )

        # Change to actual length
        self._set_response(len(discover_answer_binary))
        self.wfile.write(discover_answer_binary)

    def handle_ask(self):
        post_data = self._read_body()
        if post_data is None:
            return

        AirDropUtil.write_debug(self.config, post_data, "receive_ask_request.plist")

        try:
            ask = plistlib.loads(post_data)
            if not isinstance(ask, dict):
                raise ValueError("not a dictionary")
        except Exception as e:  # pylint: disable=broad-except
            logger.warning(f"Malformed /Ask request: {e}")
            self._send_empty(400)
            return

        clean = AirDropUtil.printable
        sender = clean(ask.get("SenderComputerName", "Unknown device"))
        items = [
            clean(f.get("FileName", "?")) if isinstance(f, dict) else "?"
            for f in ask.get("Files", [])
        ] + [f"link: {clean(url)}" for url in ask.get("Items", [])]

        peer = self.client_address[0]
        if not self._confirm(f"{sender} ({peer})", items):
            logger.info(f"Declined transfer from {sender}")
            self._send_empty(403)
            return
        self.accepted[peer] = time.monotonic() + ACCEPT_TTL

        ask_response = {
            "ReceiverModelName": self.config.computer_model,
            "ReceiverComputerName": self.config.computer_name,
        }
        ask_resp_binary = plistlib.dumps(
            ask_response, fmt=plistlib.FMT_BINARY  # pylint: disable=no-member
        )

        AirDropUtil.write_debug(
            self.config, ask_resp_binary, "receive_ask_response.plist"
        )

        self._set_response(len(ask_resp_binary))
        self.wfile.write(ask_resp_binary)

    def handle_upload(self):
        peer = self.client_address[0]
        if self.accepted.pop(peer, 0) < time.monotonic():
            logger.warning(f"Rejecting upload from {peer} without an accepted /Ask")
            self._send_empty(403)
            return

        if self.headers.get("content-type", "").lower() != "application/x-cpio":
            logger.warning(
                f"Unsupported content-type: {self.headers.get('content-type')}"
            )
            self.send_response(406)  # Unprocessable Entity
            self.send_header("Content-Type", "application/x-cpio")
            self.send_header("Content-Length", 0)
            self.send_header("Connection", "close")
            self.end_headers()
            return

        # If pipelining is not support, 'Expect: 100-continue' is sent to which we need to respond
        if self.headers.get("expect", "").lower() == "100-continue":
            self.send_response(100)
            self.send_header("Content-Length", 0)
            self.end_headers()

        if self.headers.get("transfer-encoding", "").lower() != "chunked":
            logger.warning("Expect chunked transfer encoding")
            self.send_response(400)  # Bad Request
            self.send_header("Transfer-Encoding", "Chunked")
            self.send_header("Content-Length", 0)
            self.send_header("Connection", "close")
            self.end_headers()
            return

        class HTTPChunkedReader(io.RawIOBase):
            def __init__(self, rfile, max_size, *args, **kwargs):
                super().__init__(*args, **kwargs)
                self.rfile = rfile
                self.max_size = max_size
                self.chunk = None
                self.eof = False
                self.error = None
                self.total = 0

            def readable(self):
                return True

            def _next_chunk(self):
                if self.eof:
                    self.chunk = b""
                elif self.chunk is None or len(self.chunk) == 0:
                    line = self.rfile.readline(1024).split(b";")[0].strip()
                    try:
                        length = int(line, 16)
                    except ValueError:
                        raise UploadError(f"Invalid chunk size {line[:32]!r}") from None
                    if not 0 <= length <= MAX_CHUNK_SIZE:
                        raise UploadError(f"Chunk too large ({length} bytes)")
                    if self.total + length > self.max_size:
                        raise UploadError("Upload exceeds the size limit")
                    self.chunk = self.rfile.read(length)
                    if len(self.chunk) != length:
                        raise UploadError("Connection closed mid-chunk")
                    self.rfile.readline(1024)  # strip trailing \r\n
                    self.eof = length == 0

            def readinto(self, buf):
                # libarchive calls this through ctypes, which swallows exceptions
                # (they would look like EOF), so keep the error for the caller
                try:
                    self._next_chunk()
                except (UploadError, OSError) as e:
                    self.error = e
                    return 0
                length = min(len(self.chunk), len(buf))
                buf[:length] = self.chunk[:length]
                self.chunk = self.chunk[length:]
                self.total += length
                return length

        def checked_entries(archive, dest, max_size):
            """
            Yield only plain files and directories, re-rooted inside dest
            """
            total = 0
            for count, entry in enumerate(archive):
                name = os.path.normpath(entry.pathname or "")
                if count >= MAX_ARCHIVE_ENTRIES:
                    raise UploadError("Too many archive entries")
                if not (entry.isreg or entry.isdir) or entry.linkpath:
                    raise UploadError(f"Refusing special entry {name!r}")
                if os.path.isabs(name) or name == ".." or name.startswith("../"):
                    raise UploadError(f"Refusing path outside target {name!r}")
                # the compressed stream is capped by the reader; this caps the
                # decompressed size, so a gzip bomb cannot fill the disk
                total += entry.size or 0
                if total > max_size:
                    raise UploadError("Unpacked upload exceeds the size limit")
                entry.pathname = os.path.join(dest, name)
                yield entry

        os.makedirs(self.config.receive_dir, mode=0o700, exist_ok=True)
        dest = tempfile.mkdtemp(
            prefix=time.strftime("%Y%m%d-%H%M%S-"),
            dir=os.path.realpath(self.config.receive_dir),
        )

        logger.info(f"Receiving file(s) into {dest} ...")
        start = time.time()
        reader = HTTPChunkedReader(self.rfile, self.config.max_upload_size)
        try:
            with libarchive.read.stream_reader(reader) as archive:
                libarchive.extract.extract_entries(
                    checked_entries(archive, dest, self.config.max_upload_size),
                    EXTRACT_FLAGS,
                )
            if reader.error is not None:
                raise reader.error
        except (UploadError, libarchive.ArchiveError, OSError) as e:
            logger.warning(f"Upload from {peer} rejected: {e}")
            shutil.rmtree(dest, ignore_errors=True)
            self._send_empty(400)
            return

        transferred = reader.total / 1024.0 / 1024.0
        speed = transferred / (time.time() - start)
        logger.info(
            f"File(s) received (size {transferred:.02f} MB, speed {speed:.02f} MB/s)"
        )

        self.send_response(200)
        self.send_header("Content-Length", 0)
        self.send_header("Connection", "close")
        self.end_headers()

    def do_POST(self):
        """
        Handle post requests
        """

        logger.debug(f"POST request at {self.path}")
        logger.debug(f"Headers\n{self.headers}")

        if self.path == "/Discover":
            self.handle_discover()
        elif self.path == "/Ask":
            self.handle_ask()
        elif self.path == "/Upload":
            self.handle_upload()
        else:
            logger.debug(f"POST request at {self.path}")
            self.send_response(400)
            self.send_header("Content-Length", 0)
            self.end_headers()

    def log_message(self, format, *args):
        # pylint: disable=redefined-builtin
        logger.debug(
            f"{self.client_address[0]} - - [{self.log_date_time_string()}] {format % args}"
        )
