# WoW Launcher for Mac

![WoW Launcher for Mac](docs/banner.png)

**English** · [Español](README.es.md)

A native macOS launcher that runs **World of Warcraft 3.3.5a** (the 32-bit
Windows client, DirectX 9) on **Apple Silicon** Macs, built for private
servers. The Wine engine is **bundled inside the app**: you don't need Wine,
CrossOver or Porting Kit installed.

![Platform](https://img.shields.io/badge/macOS-Apple%20Silicon-black)
![Client](https://img.shields.io/badge/WoW-3.3.5a-blue)
![License](https://img.shields.io/badge/license-MIT-green)

## Features

- **Bundled engine**: [MoBetta](https://github.com/rawdata369/MoBetta)
  v1.0.7, a Wine engine built for 3.3.5a on Apple Silicon. It fixes the
  ERROR #132 crash at character selection, speeds up x87 math with
  `x87sidecar`, and translates Direct3D 9 to Metal with `mtld3d`.
- **No game patching**: it doesn't modify client files or inject DLLs into
  the process, which matters with private-server anti-cheats.
- **Folder picker**: choose the client root folder and the launcher detects
  `Wow.exe` automatically. The folder is remembered.
- **Realm editor**: type your server host and it updates the
  `set realmlist` line in every `realmlist.wtf` it finds (client root and
  `Data/<locale>/`), preserving the rest of the file and creating a `.bak`
  backup. You can also edit the whole file.
- **Play** button, **Kill Wine** button if the game hangs, and log access.
- **Display & graphics**: resolution picker with many dimensions (your
  screen's native size and aspect scales, plus common 16:10 / 16:9 / 21:9 /
  4:3 formats), window mode, and a **max quality** preset (8x MSAA, 16x
  anisotropic filtering, max view distance and shadows). Everything is
  written to your own `WTF/Config.wtf` with a `.bak` backup — no DLL
  injection, no game-data changes. If the picture looks squashed, pick a
  resolution matching your screen's aspect ratio (the native one).
- **ReShade (experimental, off by default)**: optional post-processing
  shaders (sharpening, vibrance, SMAA). Unlike everything above, this
  **injects a `d3d9.dll` into the game folder and process**, which a
  private server's anti-cheat may flag. The launcher downloads the official
  ReShade 6.4.1 setup (SHA-256 verified; 6.5.x doesn't compile shaders
  under Wine), runs it, and can uninstall it cleanly, restoring any previous
  `d3d9.dll`. Use at your own risk.

## Requirements

- Apple Silicon Mac (M1 or later).
- Rosetta 2. If it's missing, install it with:
  `softwareupdate --install-rosetta --agree-to-license`
- Xcode Command Line Tools to build: `xcode-select --install`
- Your own WoW 3.3.5a client. This repo does **not** include game files.
- Optional: `brew install sevenzip` if extracting the engine fails.

## How to run it

```bash
git clone https://github.com/llorcasantana/wow-launcher-mac.git
cd wow-launcher-mac
bash build.sh
open "build/WoW Launcher.app"
```

`build.sh` does all the work:

1. Downloads the MoBetta v1.0.7 engine from its official GitHub release
   (resuming if the download is interrupted).
2. Verifies its SHA-256 before using it:
   `c9d298230642a6b045526251e12a24e4eb8a8709e16db3d72a2ec3d165b0d409`
3. Compiles the native SwiftUI launcher (arm64).
4. Bundles the engine into `WoW Launcher.app/Contents/SharedSupport/wine`.
5. Ad-hoc signs the app.

The resulting app weighs several hundred MB because of the bundled engine.
Since it isn't notarized, macOS may block it the first time: right-click the
app → **Open**.

If you already downloaded the engine manually, you can reuse it:

```bash
ENGINE_ARCHIVE=~/Downloads/WS12WineCX26.3_Mobetta.tar.7z bash build.sh
```

## Usage

1. Open **WoW Launcher.app**.
2. Click **Elegir carpeta…** (Choose folder) and select your 3.3.5a client
   root folder (where `Wow.exe` lives).
3. Under **Realm**, type your server host, e.g. `logon.myserver.com`, and
   click **Guardar realm** (Save realm).
4. Click **▶ Jugar** (Play). The first run creates the Wine prefix and takes
   a bit longer.

Your client stays where it is; the app doesn't copy it. Launcher data lives
outside the app:

- Wine prefix: `~/Library/Application Support/WoWLauncher/prefix`
- Log: `~/Library/Application Support/WoWLauncher/wine.log`

## Troubleshooting

- **"Falta Rosetta 2"** (Rosetta 2 missing): run
  `softwareupdate --install-rosetta --agree-to-license` and reopen.
- **macOS blocks the app**: right-click → **Open** (ad-hoc signed, not
  notarized).
- **`Wow.exe` not detected**: choose the client root, not `Data/` or
  `Interface/`.
- **The game hangs**: click **Matar Wine** (Kill Wine) and check the log
  with **Ver log** (View log).
- **Engine download interrupted**: run `bash build.sh` again; the download
  resumes from `build/cache/`.

## How it works

```text
WoW Launcher.app/
  Contents/MacOS/WoWLauncher          ← SwiftUI launcher (arm64)
  Contents/SharedSupport/wine/        ← MoBetta engine (x86_64 Wine via Rosetta 2)
    bin/wine, bin/wineserver, bin/x87sidecar
    lib/wine/…                        ← patched ntdll, mtld3d (D3D9 → Metal)
```

The launcher runs `wine Wow.exe` with its own `WINEPREFIX` and the game
folder as working directory. `x87sidecar` activates on its own because it
ships in the engine's `bin/x87sidecar`; note that setting
`ROSETTA_X87_PATH=` to an empty value turns it off.

## License

This launcher's code is released under the [MIT](LICENSE) license.

The bundled engine keeps its own licenses:

- Engine: [MoBetta](https://github.com/rawdata369/MoBetta) (LGPL-2.1), on top
  of CrossOver's Wine (LGPL-2.1), with
  [x87sidecar](https://github.com/athei/x87sidecar) (MIT) and `mtld3d`
  (Zlib). The licenses ship inside the app under
  `Contents/SharedSupport/wine/share/doc/`.
- This project is not affiliated with Blizzard Entertainment or any private
  server. Use it with your own client and under your server's rules.
