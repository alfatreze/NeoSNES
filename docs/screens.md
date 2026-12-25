# Screens

[All looks](README.md) · [Classic](classic.md) · [Smoothing](smoothing.md) · [Layers](layers.md) · [Light](light.md) · [Motion and Inspired By](motion-and-inspired.md) · **Screens**

Picture tubes, worked out from how they work instead of painted over the picture. Any other look can run on top: choose it, then pick a tube under **Screen**.

Click a picture to see every pixel. **PVM Close-up** is the PVM-20L5 magnified. While **Magnify** is on, move the mouse to look around.

## PVM-20L5

Sony's 20 inch studio monitor. Fine stripes and thin, sharp scanlines.

![PVM-20L5 next to the original](images/screen-pvm-20l5.webp)

## PVM-2030

Sony's older 20 inch monitor, with stripes almost twice as wide.

![PVM-2030 next to the original](images/screen-pvm-2030.webp)

## Living Room TV

A home TV with a slot mask, a composite cable, a softer beam, and a cooler white.

![Living Room TV next to the original](images/screen-living-room-tv.webp)

## PC Monitor

A small monitor with round dots and a very sharp beam.

![PC Monitor next to the original](images/screen-pc-monitor.webp)

## Green P1

The green screen of early computers and oscilloscopes.

![Green P1 next to the original](images/screen-green-p1.webp)

## Long Glow P39

A green screen with a slow glow, so movement leaves a trail.

![Long Glow P39 next to the original](images/screen-long-glow-p39.webp)

## Amber P3

The amber screen of office terminals.

![Amber P3 next to the original](images/screen-amber-p3.webp)

## Black and White

An old black and white TV.

![Black and White next to the original](images/screen-black-and-white.webp)

## Radar P7

A blue flash, then a yellow-green glow that lasts for seconds.

![Radar P7 next to the original](images/screen-radar-p7.webp)

## How it works

1. **Signal:** the picture passes through an amplifier of limited speed, or through a full composite encode and decode.
2. **Beam:** current follows a 2.4 power of the signal. The spot gets wider as it gets brighter, and the total light stays right.
3. **Mask:** stripes, slots, or dots, at their real size. When they are too fine for your screen they blend evenly, as they do from a normal distance.
4. **Phosphor:** color from its light spectrum, and afterglow from its fading curve.
5. **Glass:** light trapped in the faceplate comes back as a faint ring around bright things.
6. **Your screen:** colors it cannot show move toward gray at the same brightness. On an HDR display, bright lines go above normal white.

## Fitting your display

An LCD or OLED pixel is made of red, green, and blue parts that sit next to each other. **Display pixels** works out the light for each part where it really is. **Auto** does this on a Mac's built-in display at its native resolution. For another display, choose its layout.

The stripes of a tube can be finer than your pixels. Stripes a few pixels wide are resized to a whole number of pixels, which avoids slow color bands. When they are too fine to show, they are left out. Magnify to see them at their true size.

Set the picture size to **Whole Steps** to give every scanline the same number of pixels.

## Tube size

A scanline on a small picture is thinner than on a real set, so it is harder to see. **Tube size** makes the scanlines and stripes 1.5 or 2 times larger, while the game keeps its own pixels and sharpness. **Stripes** turns the colored stripes, slots, or dots off or on.

## On the Pocket

**Pocket mode** shows what a tube filter in a Pocket core would send: 800x612 pixels, worked out with the same whole numbers as the core. It can draw a PVM and a TV.

Held at 35 cm, a scanline on the Pocket looks about as fine as on a 20 inch TV two meters away, and much finer than on a PVM at a desk. A **Tube size** of 1.5x comes close to the PVM.

The Pocket's screen is too coarse for real PVM stripes. **Stripes** set to **On** draws wider ones instead, and also makes the picture brighter in most scenes.

![The Pocket's PVM at three sizes, and its TV](images/screen-pocket.webp)

Pocket mode has two picture sizes of its own:

- **Real Size** draws the Pocket as large as it is in your hand. Most displays have fewer pixels in that space than the Pocket, so the finest scanlines look softer and less even than on the real screen. In a short window, the lower part of the Pocket is cut off.
- **Pixel for Pixel** shows each pixel of the core's picture as one pixel of your display. On a MacBook that is about 1.2 times the size of the Pocket's screen.

## Where the numbers come from

| | Source |
|---|---|
| PVM-20L5 spot and stripe width | Fitted to close-up photos of a real Sony BVM-20F1U, a tube of the same size. One white pixel comes out within about 9% of the photo |
| Color of the red, green, and blue phosphors | A measured monitor ([Psychtoolbox](https://github.com/Psychtoolbox-3/Psychtoolbox-3)). For the PVMs and the TV, green is adjusted to the SMPTE C standard |
| Stripe spacing of the PVMs, fading of P1 and P3 | Published figures |
| Living Room TV | Spacing and glass from Philips data sheets, spot and mask shape from photos of two Philips sets |
| Spot size of the green, amber, and black and white tubes | Philips data sheets |
| Halo size, light trapped in the glass | Optics |
| PVM-2030 and Radar P7 spots, the PC monitor, focus in the corners | Estimates |
| Fading of P39, P4, and P7 | Estimates |

Photos show size and shape well, but not exact brightness, so gamma is still the usual 2.4. Curved glass, the visible scan within a picture, and the faint afterglow of color tubes are left out.

[All looks](README.md) · [Classic](classic.md) · [Smoothing](smoothing.md) · [Layers](layers.md) · [Light](light.md) · [Motion and Inspired By](motion-and-inspired.md) · **Screens**
