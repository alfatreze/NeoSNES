![NeoSNES](art/banner.png)

NeoSNES is a Super NES emulator for the Mac that treats the picture as layers. It knows which background or sprite drew every pixel, so it can light, shade, smooth, or blur each one on its own while you play.

It is a fork of [Snes9x](https://github.com/snes9xgit/snes9x) 1.62.3 with a new Mac app around it. It started as a place to try out video filters for the Analogue Pocket.

## Looks

The original is always on the left. Click a picture to see every pixel.

### Little Diorama

Inspired by Octopath Traveler: a small model world in evening sun, with blur near and far, long shadows, and floating dust.

![Little Diorama next to the original](docs/images/little-diorama.webp)

### Real Light

Bright things light up what is around them, and solid things block the light.

![Real Light next to the original](docs/images/real-light.webp)

### Torch

The hero carries a light. Walls and characters block it, and brightness moves in steps like pixel art.

![Torch next to the original](docs/images/torch.webp)

### Light Shafts

Sunbeams from above, cut by whatever is in their way.

![Light Shafts next to the original](docs/images/light-shafts.webp)

### Painted

Soft shapes with clear color areas, like paint. New for NeoSNES.

![Painted next to the original](docs/images/painted.webp)

### PVM-20L5

A Sony studio monitor, modeled from the beam to the glass.

![PVM-20L5 next to the original](docs/images/screen-pvm-20l5.webp)

### Around the Clock

Inspired by Sea of Stars: a full day passes in 90 seconds. These are two moments of it.

![Around the Clock next to the original](docs/images/around-the-clock.webp)

**[See all 44 looks](docs/README.md):** [Classic](docs/classic.md), [Smoothing](docs/smoothing.md), [Layers](docs/layers.md), [Light](docs/light.md), [Motion and Inspired By](docs/motion-and-inspired.md), [Screens](docs/screens.md)

## What it does

- **Looks:** over 40 presets, from simple smoothing to real light that walls and characters block. Every setting can be changed live and saved as your own look.
- **Pocket mode:** shows only what an Analogue Pocket core could plausibly do. Settings marked with a seal are built into a core already, the ones with a question mark are estimates, and the rest are off. It draws the Pocket at its real size on your display, and previews a tube filter for the core.
- **Screens:** nine picture tubes, from a Sony studio monitor to a green computer screen, modeled from the beam to the glass and fitted to the pixels of your display.
- **Split view:** compare any look with the original, or Pocket mode with the full effects.
- **Game browser:** covers or a list, with categories and a search that knows names, genres, regions, and the extra chips inside cartridges. Try "superfx" or "sa1".
- **Settings per game:** kept in one small file for each game.

NeoSNES comes with no games. It lists the ones in your OpenEmu library, covers included, and any folder you add. OpenEmu's files are only read.

## Install

You need a Mac with Apple silicon and macOS 14 or later.

1. Download the `.dmg` from [Releases](https://github.com/alfatreze/NeoSNES/releases/latest), open it, and drag **NeoSNES** to **Applications**.
2. Open NeoSNES once. macOS will say it cannot check the app, because it has an ad-hoc signature and no Apple notarization. Close that message.
3. Go to **System Settings → Privacy & Security**, scroll down, and click **Open Anyway**.

If macOS says the app is damaged, clear the download flag once and open it normally:

```bash
xattr -cr "/Applications/NeoSNES.app"
```

The download leaves out hq2x, hq4x, xBR, and the one look that uses xBR on sprites. They need FFmpeg, so build NeoSNES yourself to get them.

## Build

You need a Mac with macOS 14 or later and Xcode or its command line tools.

```bash
./build.sh
```

This makes `NeoSNES.app` in the same folder. `./build.sh release` makes the download in `dist/`. hq2x, hq4x, and xBR come from FFmpeg and are included if Homebrew has it installed (`brew install ffmpeg`).

## Keys

| Key | Controller | |
|---|---|---|
| Arrows | D-pad or left stick | D-pad |
| X, Z, S, A | Right, bottom, top, left button | A, B, X, Y |
| Q, W | L1, R1 | L, R |
| Return, Shift | Menu, Options | Start, Select |
| Space, `.` | L2 + right, L2 + bottom button | Pause, next frame |
| Tab | R2 | Fast, while held |
| `[`, `]` | L2 + D-pad left, right | Previous look, next look |
| `/` | L2 + D-pad up | Split view, drag to move it |
| C | Right stick press | Original picture, while held |
| P | L2 + D-pad down | Pocket mode |
| ⌘S, ⌘L | L2 + R1, L2 + L1 | Save state, load state |

Change any of them in **NeoSNES → Settings…** (⌘,) or with the controller button in the toolbar. Click a button in the drawing or the list, then press a key or a button. If it was already in use, the two trade places. The game pauses while that window is in front, and everything you press lights up there.

Controllers go through macOS, so any that it supports as a game controller should work. None has been tested yet. Buttons are matched by position, or by letter if you prefer.

Click a character to make the torch and trails follow it.

## Limits

- No multitap, mouse, light gun, or Satellaview support.
- Pocket mode is an estimate until an effect has been built and measured.
- Games are kept as they are: saves and states go to `~/Library/Application Support/NeoSNES`.

## Where things are

- `core/`: Snes9x, plus the layer output in `gfx.cpp`, `gfx.h`, and `tileimpl*`
- `app/Engine.m`: runs the core, finds the hero and the front scenery, and draws the picture
- `app/Looks.metal`: the effects
- `app/Tubes.h`: the numbers for each picture tube
- `app/Looks.txt`, `app/Params.h`, `app/Genres.txt`: the presets, the settings, and the genres
- `app/main.swift`, `app/Library.swift`: the window and the game browser
- `app/Input.swift`, `app/Buttons.swift`: keys and controllers, and the window to change them
- `tests/check.m`: draws a scene with any look, without a window
- `tests/mapping.swift`: checks keys and controllers without hardware

## License

NeoSNES follows the [Snes9x license](LICENSE): free to use, change, and share for non-commercial purposes, with the notice kept. It may not be sold or used to promote a commercial product.

NeoSNES is not affiliated with or endorsed by the Snes9x team or Nintendo. Super NES is a trademark of Nintendo.
