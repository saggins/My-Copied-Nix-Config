#!/usr/bin/env bash
set -euo pipefail

# Poll the Nextcloud WebDAV folder and pull new PDFs into the Obsidian vault.
#
# Environment (set by nextcloud-pdf-watcher.service):
#   NC_URL       https://workhorse.<tailNet>   (Caddy terminates TLS)
#   NC_USER      Nextcloud account whose /files are polled
#   NC_FOLDER    Folder inside that account's files (created if missing)
#   NC_PASSFILE  File containing the account password (sops secret)
#   VAULT_INBOX  Destination dir in the Obsidian vault (Miyo reindexes it)
#   STATE_DIR    Keeps last-known modification times between runs
#
# Unreachable server exits cleanly so the timer keeps ticking until Nextcloud
# is deployed. Only .pdf files are pulled; other files stay on the server.

python3 - <<'PY'
import email.utils
import http.client
import json
import os
import ssl
import sys
import urllib.error
import urllib.parse
import urllib.request

base = os.environ["NC_URL"].rstrip("/")
user = os.environ["NC_USER"]
folder = os.environ["NC_FOLDER"]
passfile = os.environ["NC_PASSFILE"]
inbox = os.environ["VAULT_INBOX"]
state_dir = os.environ["STATE_DIR"]

with open(passfile) as f:
    password = f.read().strip()

auth = "Basic " + (__import__("base64").b64encode(f"{user}:{password}".encode()).decode())
url_to = urllib.parse.urljoin(base, urllib.parse.quote(
    f"/remote.php/dav/files/{user}/{folder}") + "/")
state_path = os.path.join(state_dir, "state.json")


def request(method, url, body=None, headers=None):
    h = {"Authorization": auth, **(headers or {})}
    return urllib.request.Request(url, data=body, headers=h, method=method)


def try_call(req, allow=()):
    try:
        return urllib.request.urlopen(req, timeout=30)
    except urllib.error.HTTPError as e:
        if e.code in allow:
            return None
        raise
    except (urllib.error.URLError, OSError) as e:
        print(f"Nextcloud not reachable ({e}); skipping this tick")
        sys.exit(0)


# Create the folder on first run; 405 means it already exists
r = try_call(request("MKCOL", url_to), allow=(405,))
if r is not None:
    r.read()

body = (b'<?xml version="1.0"?>\n'
        b'<d:propfind xmlns:d="DAV:"><d:prop><d:getlastmodified/></d:prop>'
        b'</d:propfind>')
h = {"Depth": "1", "Content-Type": "application/xml"}
r = try_call(request("PROPFIND", url_to, body=body, headers=h))
xml = r.read()

import xml.etree.ElementTree as ET
ns = "{DAV:}"
entries = {}
for resp in ET.fromstring(xml).iter(ns + "response"):
    href = resp.findtext(ns + "href") or ""
    if href.endswith("/"):
        continue  # a folder
    name = urllib.parse.unquote(urllib.parse.urlsplit(href).path.rsplit("/", 1)[-1])
    mod = resp.findtext(ns + "getlastmodified")
    entries[name] = (
        email.utils.parsedate_to_datetime(mod).timestamp() if mod else 0.0)

try:
    with open(state_path) as f:
        state = json.load(f)
except (OSError, ValueError):
    state = {}

changed = False
os.makedirs(inbox, exist_ok=True)
for name, mtime in entries.items():
    if mtime <= state.get(name, 0.0) or not name.lower().endswith(".pdf"):
        continue
    safe = name.replace("/", "_")
    tmp = os.path.join(inbox, f".{safe}.part")
    dst = os.path.join(inbox, safe)
    file_url = url_to + urllib.parse.quote(name)
    with urllib.request.urlopen(request("GET", file_url), timeout=120) as src:
        with open(tmp, "wb") as dst_f:
            dst_f.write(src.read())
    os.replace(tmp, dst)
    print(f"downloaded {name} -> {dst}")
    state[name] = mtime
    changed = True

if not changed:
    print("no new PDFs")
os.makedirs(state_dir, exist_ok=True)
with open(state_path, "w") as f:
    json.dump(state, f)
PY
