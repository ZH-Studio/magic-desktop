# Solar Wallpaper — Native Metal 3D Dynamic Wallpapers & Screen Savers for macOS

**English** | [简体中文](README.zh-CN.md)

An ultra-low-power, real-time 3D dynamic desktop wallpaper and system screen saver suite built natively in **Swift + Metal** for Apple Silicon Macs. Powered by a zero-coupling plugin architecture (`WallpaperKit`), both the menu-bar desktop host and the macOS screen saver share the exact same GPU rendering engines—switch scenes in milliseconds with zero black flashes, and synchronize your screen saver with a single click.

## Real-Time Metal Screenshots

| Sonoma Horizon · Canonical Golden Hour | Sonoma Horizon · Daylight Valley & Grazing Herd |
| :---: | :---: |
| ![Sonoma Golden Horizon](docs/images/sonoma-golden-horizon.jpg) | ![Sonoma Daylight Pasture](docs/images/sonoma-day-pasture.jpg) |
| **Golden Gate · Pacific Sunset** | **Golden Gate · Full Moon & Milky Way** |
| ![Golden Gate Sunset](docs/images/goldengate-sunset.jpg) | ![Golden Gate Moonlight](docs/images/goldengate-moonlight.jpg) |
| **Sonoma Horizon · Lunar Ephemeris & Starlit Pines** | **Solar System · Real-Time Ephemeris Orrery** |
| ![Sonoma Starry Moon](docs/images/sonoma-starry-moon.jpg) | ![Solar System](docs/images/solar-system.jpg) |

## Built-In Dynamic Wallpapers & Screen Savers

| Scene | Rendering Core | Real-Time Astronomy, Ecology & Visual Highlights |
|---|---|---|
| **Solar System** | JPL/Standish planetary elements + Meeus lunar series + 80 ASTC textures | Real-date heliocentric orbits and axial rotations, solar corona, Saturn's rings, Comet Encke, asteroid/Kuiper belts, and time-lapse speeds from `1x` real time up to `1s = 1 week` |
| **Golden Gate** | 100% procedural 3D Metal coastal scene calibrated to *Golden Gate Sunset* | 1937 riveted International Orange suspension towers & Fort Point, basal-skirted Franciscan sea stacks, cross-swell Pacific breakers with dual-layer lace foam, NOAA 4-constituent tides, diurnal gulls, J2000 Milky Way/M31, and Meeus 3D lunar phases |
| **Sonoma Horizon** | 205m aerial 3D vineyard valley & GPU-instanced mixed forest | Three-tiered rolling hills with 78+ 3D VSP vine rows, instanced coastal redwoods & autumn valley oaks, 34 articulated cattle & sheep that graze by day and stroll into the woods at dusk, drifting cloud gobos, soft-depth valley mist, diurnal red-tailed hawks, rose-gold dawn, and Purkinje night vision |

## Requirements

- **Hardware**: Apple Silicon Mac (`M1` or later — relies on Apple GPU hardware ASTC 6×6 texture decoding and on-chip `.memoryless` Tile Memory)
- **OS**: macOS 14 Sonoma or later (for one-click screen saver integration; desktop wallpaper mode supports macOS 13+)
- **Toolchain** *(for building from source)*: Xcode 16+ (includes Swift 6 and `swift-testing`). On Xcode 15, install a [Swift.org 6.0+ toolchain](https://www.swift.org/install/macos/)—the build scripts detect and activate `TOOLCHAINS=swift` automatically.

## Quick Start

You can either download the **prebuilt Release archive** (no Xcode required) or **build from source** in ~15 seconds.

### Option A: Download Prebuilt Release (No Xcode Required)

1. Download the latest `SolarWallpaper-v*-macos-arm64.zip` from [**GitHub Releases**](../../releases) and unzip it.
2. Because release builds are ad-hoc signed without a paid Apple Developer ID notarization certificate, clear macOS Gatekeeper's quarantine flag once, install to `/Applications` (and optionally `~/Library/Screen Savers/`), and start:

```bash
cd ~/Downloads/SolarWallpaper-v1.2.3-macos-arm64
xattr -cr SolarWallpaper.app SolarSaver.saver

# Trial run directly:
open SolarWallpaper.app

# Or install permanently with auto-start & crash-recovery watchdog:
rm -rf /Applications/SolarWallpaper.app && cp -R SolarWallpaper.app /Applications/
mkdir -p ~/Library/Screen\ Savers && rm -rf ~/Library/Screen\ Savers/SolarSaver.saver && cp -R SolarSaver.saver ~/Library/Screen\ Savers/
./install-watchdog.sh /Applications/SolarWallpaper.app
```

---

### Option B: Build from Source

All 158 pre-baked ASTC/PNG texture mipmaps are included in the repository—no Python or external asset tools are needed to build and run from source:

#### 1. Build & Trial Run (No Installation Required)

```bash
git clone https://github.com/ZH-Studio/magic-desktop.git
cd magic-desktop

# Build Release app bundle (-> dist/SolarWallpaper.app)
./Scripts/make-app.sh

# Launch directly
open dist/SolarWallpaper.app
```

> **Where is the app?** `SolarWallpaper` runs as a lightweight menu-bar agent (`LSUIElement=true`) and **does not show an icon in the Dock**. Once launched, the 3D wallpaper appears behind your desktop icons across all displays and Spaces. Click the **icon in the top-right macOS menu bar** to:
> - Switch instantly between **Solar System**, **Golden Gate**, and **Sonoma Horizon**
> - Toggle performance modes (**Power Saver** on-demand frames vs. **Smooth 24 fps**) or pause rendering
> - Choose time modes (**Real Time**, **Canonical Golden Hour**, `1s = 10 min`, `1s = 1 hour`, `1s = 1 day`)
> - Click **Quit** to restore your original system wallpaper immediately.

#### 2. Install to `/Applications` with Auto-Start & Watchdog (Recommended)

If you ran the trial bundle above, click **Quit** in the menu bar first, then install to `/Applications` and register the `launchd` watchdog agent (starts at login and recovers automatically from display hot-plug events):

```bash
rm -rf /Applications/SolarWallpaper.app
cp -R dist/SolarWallpaper.app /Applications/SolarWallpaper.app
./Scripts/install-watchdog.sh /Applications/SolarWallpaper.app
```

When updating `/Applications/SolarWallpaper.app` after pulling new commits, restart via `launchctl` (**do not run `open` manually while the watchdog is active**, to avoid running duplicate instances):

```bash
launchctl kickstart -k gui/$(id -u)/com.zhstudio.solarwallpaper.watchdog
```

#### 3. Build & Enable the System Screen Saver (Optional)

```bash
./Scripts/make-saver.sh   # Builds and installs SolarSaver.saver into ~/Library/Screen Savers/
```

Once installed, click **Set as Screen Saver** in the menu-bar menu to activate it with one click (if macOS screen saver idle time was set to *Never*, it defaults to 5 minutes; click again to restore). Switching wallpapers or time scales in the menu bar automatically syncs to the screen saver.

### Clean Uninstall

```bash
# Remove only the auto-start watchdog (keeps the app installed):
./Scripts/install-watchdog.sh --uninstall

# Full removal (watchdog + desktop app + screen saver):
./Scripts/install-watchdog.sh --uninstall
pkill -x SolarWallpaper 2>/dev/null || true
rm -rf /Applications/SolarWallpaper.app ~/Library/Screen\ Savers/SolarSaver.saver
```

## Development, Testing & Procedural Texture Baking

```bash
# On Xcode 16+ (Swift 6 default):
swift build
swift test

# On Xcode 15.x with a Swift.org 6.0+ toolchain installed:
TOOLCHAINS=swift swift build
TOOLCHAINS=swift swift test   # 79 automated tests (ephemeris, golden baseline, 3D geometry, livestock kinematics, GPU probes)
```

To re-bake the offline procedural ASTC 6×6 7-mip PBR texture atlases for *Golden Gate* or *Sonoma Horizon* after modifying texture generators (requires `astcenc` 5.x plus Python `numpy` and `Pillow`):

```bash
python3 Scripts/generate_goldengate_textures.py
python3 Scripts/generate_sonoma_textures.py
```

## Repository Structure

```
Sources/
├── WallpaperKit/          # Plugin protocol, dual-mode simulation clock, shared SkyEphemeris, Display P3 surfaces & shared config
├── PaperSaverKit/         # Programmatic macOS 14+ screen saver store controller (MIT vendored)
├── SolarSystem/           # Plugin 1: Solar System (zero coupling with other scenes)
├── GoldenGate/            # Plugin 2: Golden Gate (zero coupling with other scenes)
├── SonomaHorizon/         # Plugin 3: Sonoma Horizon (zero coupling with other scenes)
├── SolarWallpaperApp/     # Menu-bar desktop host (LSUIElement, no Dock icon)
└── SolarSaver/            # System screen saver host (GCD 24 fps + triple-buffered zero-copy IOSurface)
```

## Performance & Energy Efficiency

- **Apple Silicon TBDR Architecture**: 4x/2x MSAA color and depth attachments live entirely in `.memoryless` on-chip Tile Memory, paired with dirty-flagged `2048²` shadow caching, `1920p` Display P3 supersampling, and `MTLCommandBuffer` backpressure to eliminate off-chip bandwidth stalls.
- **Desktop Wallpaper**:
  - **Power Saver**: Up to 60s/frame for Solar System and 4s/frame for 3D landscapes (~0% idle CPU/GPU; halts automatically when displays sleep).
  - **Smooth 24 fps**: **3.4–5.5 ms** steady-state GPU frame time (~8%–12% system GPU) and ~**0.3% CPU**, keeping window dragging buttery smooth.
- **Screen Saver**: Triple-buffered `IOSurface` zero-copy presentation averaging **0.7% CPU**.

## Manual Verification Checklist

- [ ] Wallpaper appears behind desktop icons across all displays and Spaces; switching scenes produces zero black flashes
- [ ] Desktop icons remain clickable and marquee-selectable
- [ ] Automatically recovers after display sleep/wake, clamshell close/open, or external monitor hot-plugging
- [ ] Switching Real Time / Canonical Golden Hour / `1s=10m` / `1s=1h` / `1s=1d` transitions smoothly without jumps
- [ ] Enabling **Set as Screen Saver** activates the screen saver matching the active wallpaper and time scale
- [ ] Quitting the app immediately restores the user's previous macOS desktop wallpaper

## License & Attribution

Source code is released under the **Apache License 2.0 with the ZH-Studio Additional Terms**; see [LICENSE](LICENSE) for the full bilingual text (Chinese and English; the Chinese text prevails). In short:

- **Allowed**: any noncommercial use, modification, and distribution, including modified versions, as long as the complete license text is included and modifications are marked.
- **Written authorization required**: Commercial Use requires prior written authorization from ZH-Studio. This covers selling or charging for the software, bundling it with paid goods or services, paid hosting or support based on it, and use by a business in its operations (in-store or exhibition display, advertising videos, paid courses, and the like). To request authorization, please open an Issue.
- **Not Commercial Use**: personal use as a wallpaper or screen saver, including on a work computer, and appearance as a desktop background in videos, streams, or articles you create.

This is a source-available license, not an open-source license under the OSI definition.

- **Solar System** planetary texture maps (`Sources/SolarSystem/WallpaperRenderer/Resources/textures/`) are courtesy of [SolarSystemScope](https://www.solarsystemscope.com/textures/) under [CC BY 4.0](Sources/SolarSystem/WallpaperRenderer/Resources/textures/ATTRIBUTION.md).
- **PaperSaverKit** (`Sources/PaperSaverKit/`) is derived from PaperSaver / Aerial community work under the [MIT License](Sources/PaperSaverKit/LICENSE).
- All 3D meshes and PBR textures in **Golden Gate** and **Sonoma Horizon** are 100% procedurally generated by scripts and algorithms in this repository and contain no copyrighted third-party imagery or video assets.
