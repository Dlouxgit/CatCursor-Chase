# CatCursor Chase

[简体中文](README.md)

This is a macOS variant of [SpaceX-Vision/CatCursor](https://github.com/SpaceX-Vision/CatCursor). The pet follows the mouse, while the click marker shows the actual click position. This repository records the changes we build and use ourselves.

## Our changes

- **Chase Mode:** The pet can trail farther behind the mouse and catch up after it stops. Dragging uses normal tracking. Toggle it in Settings or the menu bar.
- **Black dot:** A black dot with a white outline marks the click position by default. The red laser dot and system pointer remain available in Settings.
- **30 FPS option:** Choose a 30, 60, or 120 FPS animation limit to adjust resource use.
- **Fullscreen idle fade:** After about 2 seconds without mouse activity over fullscreen content, the pet and click point fade out over about 0.45 seconds. Mouse movement brings them back immediately. This can be disabled in Settings.
- **Temporary hide shortcut:** Press **⌃⇧C** (Control + Shift + C) to hide the pet and click marker and restore the system pointer. Press it again to resume. The menu bar offers the same action and indicates if shortcut registration fails.

## Build and use

Requires macOS 14 or later and the Xcode command line tools. Run from the repository root:

```sh
zsh build.sh --keep-app
"dist/猫猫光标.app/Contents/MacOS/CatCursor" --self-test
```

The build script creates a ZIP for the current Mac architecture in `dist/`. `--keep-app` also keeps a runnable app. macOS may ask you to approve opening this locally signed build the first time.

This build does not automatically check for or notify you about upstream releases.

## Credits and license

**Artwork source**　[@bitan_builds](https://x.com/bitan_builds)

**Upstream project**　[SpaceX-Vision/CatCursor](https://github.com/SpaceX-Vision/CatCursor)

The program code retains the upstream [MIT license](LICENSE).
