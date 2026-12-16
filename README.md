# Dusk

A tiny macOS menu bar app that dims your external monitor after sunset. No Electron — just a single Swift file.

<p align="center">
  <img width="128" alt="Dusk icon" src="AppIcon.png">
</p>

## Features

- **Sunset schedule** — one brightness by day, another after dark, timed to your local sunrise and sunset
- **Real backlight control** — changes the monitor's own brightness over DDC/CI, not a software overlay
- **Menu bar slider** — adjust by hand; the schedule takes over again at the next sunrise or sunset
- **Survives sleep** — re-sends brightness after wake and when a display is plugged in
- **Menu bar icon** — sun over the horizon by day, a set sun by night
- **Launch at login** — toggle it from the menu

## Install

Download it from [slooops.com/dusk](https://slooops.com/dusk/), or build it yourself:

```bash
git clone https://github.com/slooops/Dusk.git
cd Dusk
./build.sh
cp -R build.noindex/Dusk.app /Applications/
```

On first launch, allow location access so Dusk can work out sunrise and sunset. Without it, Dusk assumes 7 AM and 7 PM.

## How it works

Every minute Dusk works out whether it's day or night from your approximate location (using the standard sunrise equation), and when that changes it sends the new brightness to every external display with `m1ddc display <uuid> set luminance <n>`. [m1ddc](https://github.com/waydabber/m1ddc) (MIT) is vendored in `Vendor/m1ddc` and built into the app as a helper, so there's nothing extra to install.

Dusk only writes brightness, never reads it back, because many monitors don't answer DDC reads even though they accept writes.

## Compatibility

Works with most external monitors that support DDC/CI, connected over USB-C, DisplayPort, Thunderbolt, or a supported built-in HDMI port.

Won't work with:

- **Intel Macs** — m1ddc is Apple Silicon only
- **Apple Studio Display, Pro Display XDR, LG UltraFine** — these are controlled over USB, not DDC; use the Mac's own brightness keys
- **DisplayLink docks and some USB-C hubs** — they don't pass DDC through
- **Monitors with DDC/CI turned off** — check your monitor's on-screen menu (often under General or Settings)

macOS Night Shift already applies to external displays, so Dusk doesn't touch color temperature.

## Requirements

- macOS 13+ (Ventura or later)
- Apple Silicon

## Building

Just run `./build.sh`. It compiles a single Swift file with `swiftc`, plus the m1ddc helper with `clang` — no Xcode project needed. The app icon is an Icon Composer file (`Dusk.icon`) and is only built in when full Xcode is installed.

## License

MIT
