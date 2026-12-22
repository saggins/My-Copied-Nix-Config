# Print Vault

A small local Electron app for the prints that came out right. Launch it when you need it;
there is no server and nothing runs in the background.

Each print keeps:

- the files worth saving: STL, STEP, 3MF, SCAD/SolidCraft sources, G-code, photos
- notes on what was changed to make it good (tolerances, gaps, XY compensation, orientation)
- versions, each with a label, date, note and its own files
- a print log: date, version, how many, result (good / ok / fail), notes
- material, slicer preset, tags, the CAD project folder and the source link

## Opening files in PrusaSlicer

Tick files anywhere in the library to build a queue, then **Open in PrusaSlicer** launches one
slicer process with all of them, so several models land on one plate. **Export to folder…**
copies the queued files out instead, and every file has **Save as…** and **Reveal**.

The slicer command is a setting (default `prusa-slicer`, or set `PRINT_VAULT_SLICER`).
For the Flatpak 3.0 beta use `flatpak run com.prusa3d.PrusaSlicer`.

## Where the data lives

```
~/Prints/                    library folder (Settings)
  umm-lock-and-stand/
    print.json               everything except the files
    files/
      umm_lock_and_stand.3mf
      stand_146_vertical_umm.sc
```

No database: the folder is the data. The first photo in a print, or else the thumbnail inside
the first 3MF, is used as its cover. Files copied into `files/` by hand are picked up the next
time the print is opened. `print.json` is forgiving: missing fields get defaults.

This layout is deliberate so a WebDAV mirror can be added later by syncing the library folder
as-is (`settings.json` in Electron's user-data dir already reserves a `webdav` block).

## Development

```sh
cd pkgs/print-vault/app
nix shell nixpkgs#nodejs nixpkgs#electron -c node --test "test/*.test.js"   # unit tests
nix shell nixpkgs#electron -c electron .                           # run from source
nix build .#print-vault                                            # package (runs the tests)
```
