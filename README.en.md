# YarimasuneSugi

[日本語](README.md)

A rootless SpringBoard tweak for iOS that fills the Home Screen with app icons and plays any video as an icon mosaic. Each cell picks the app icon whose color is closest to that region of the frame, so identical icons may appear side by side. Long-press an empty area on the Home Screen for 10 seconds to start playback.

## How It Works

Like BadAppleSB, playback starts when you long-press an empty area of the Home Screen for 10 seconds. Touches on icons, widgets, the Dock, the Search button, or the status bar region are ignored, and the gesture does not trigger while a folder is open. If Home Screen editing mode activates during the long press, it is exited automatically as playback begins.

Home Screen and App Library icons are collected from `SBHIconManager`. Hidden system apps that do not appear on the Home Screen (such as Print Center, Feedback, and Field Test) are enumerated via `SBApplicationController` and `LSApplicationWorkspace`, with icons loaded through `+[UIImage _applicationIconImageForBundleIdentifier:format:scale:]`. Icons matching LaunchServices' generic placeholder, nearly transparent icons, and solid-color blank icons are excluded, and duplicate icon artwork shared across multiple apps is deduplicated. The resulting icon set is cached while SpringBoard is running.

At the start of playback, the tweak computes each icon's average color (in Oklab) and color variance to build a 5-bit-per-channel RGB lookup table. When `Brightness Reproduction` is on, 6 opacity levels per icon are included as candidates so dark areas are shown with translucent icons. If the difference from the previous frame's icon is negligible, the cell is left unchanged to suppress flicker. Each lookup table entry holds the 8 closest icons, and setting `Same-Icon Adjacency` below 100% penalizes candidates that match orthogonal neighbors so adjacent cells prefer different icons.

Videos are played with audio using `AVPlayer`, and downscaled BGRA frames are retrieved from `AVPlayerItemVideoOutput`. On each `CADisplayLink` tick, the tweak computes the average color of every cell and updates only the `CALayer` instances that changed. The video track's `preferredTransform` (such as portrait recording rotation) is applied.

Square cells tile the screen, and the number of cells along the longer screen edge is configurable. Video frames are scaled with Aspect Fill, cropping any overflow. When `Orientation` is set to `Auto`, landscape videos rotate so the top edge of the device (notch side) is on the left, while portrait videos play upright. Home Screen icons, the Dock, and the status bar are hidden during playback.

Playback stops and restores the Home Screen on a double tap, screen lock, Cover Sheet presentation, navigation away from the Home Screen, or reaching the end of the video.

## Settings

Configure the tweak under **YarimasuneSugi** in the Settings app (localized in English and Japanese, defaulting to English). Toggling `Enabled` takes effect immediately; other settings apply on the next playback.

| Setting | Description |
|---|---|
| `Enabled` | When turned off, long-pressing will not start playback |
| `Video to Play` | Choose from added videos. If unset or if the chosen file was removed, the first video in the folder plays |
| `Add Video from Files…` / `Add Video from Photos…` | Copies the selected video into `/var/mobile/Library/YarimasuneSugi/Videos` and sets it as the active video |
| `Delete Selected Video` | Deletes the currently selected video from the folder |
| `Icon Density` | Number of icons along the longer screen edge: `Coarse` (40) / `Standard` (56) / `Fine` (72) / `Ultra-Fine` (96) |
| `Same-Icon Adjacency` | How much identical icons are allowed next to each other (0–100%, in 5% steps). 100% prioritizes closest color; lower values trade slight color accuracy to pick a different icon from neighbors |
| `Orientation` | `Auto` / `Portrait` / `Landscape` |
| `Brightness Reproduction` | Displays icons with lower opacity in dark areas |

You can also place video files (`mp4` / `m4v` / `mov` / `3gp`) directly into `/var/mobile/Library/YarimasuneSugi/Videos` using a file manager.

Long-pressing when no videos have been added shows an error message (`No videos to play`) in the center of the Home Screen instead of starting playback. An error message is also shown if the video cannot be read or if no app icons can be collected.

## Tested Environment

- **iPhone 12 mini** (`iPhone13,1` / iOS 17.0 build `21A329` / Dopamine rootless / ElleKit)

Package dependencies are `mobilesubstrate (>= 0.9.5000)`, `preferenceloader`, and `firmware (>= 15.0)`. Per-frame render time (release build) on iPhone 12 mini was approximately 4 ms at Standard (56) and 9 ms at Ultra-fine (96).

Because this tweak shares the same activation gesture as BadAppleSB, `com.yyyywaiwai.badapplesb` is listed under `Conflicts`. Install only one of the two tweaks at a time.

## Installation

Add the repository `https://repo.yyyywaiwai.com/` to Sileo or Zebra and install YarimasuneSugi from it. Future updates are delivered through the package manager as well:

- On the device, open [repo.yyyywaiwai.com](https://repo.yyyywaiwai.com/) and tap **Add to Sileo**. For Zebra, choose **Add to Zebra** from the ▼ next to it.
- Or open the Sources tab in Sileo or Zebra, tap **+**, and enter `https://repo.yyyywaiwai.com/`.

No video files are bundled in the package. Add a video under **Settings → YarimasuneSugi** after installation.

## Build and Manual Installation

Requires Theos and `iPhoneOS16.5.sdk` from [theos/sdks](https://github.com/theos/sdks) (an SDK with PrivateFrameworks is needed because the preference bundle links against `Preferences.framework`). Place the SDK in `$THEOS/sdks/` (defaults to `~/theos` when `THEOS` is unset). For `arm64e`, use a [toolchain supporting the iOS 14+ arm64e ABI](https://theos.dev/docs/arm64e-deployment). `make package` inspects the built dylibs and aborts packaging if the legacy ABI (`arm64e.old`) is detected.

```bash
make clean package FINALPACKAGE=1
```

Transfer the `.deb` generated in `packages/` to your device, install it, and reload SpringBoard:

```bash
dpkg -i com.yyyywaiwai.yarimasunesugi_0.1.0_iphoneos-arm64.deb
sbreload
```

Pushing a `v<Version>` tag builds the package in GitHub Actions, attaches it to the GitHub Release, and publishes it to [yyyywaiwai Repo](https://repo.yyyywaiwai.com/).

## Project Structure

| Path | Role |
|---|---|
| `.github/workflows/ci.yml` | GitHub Actions build and release workflow |
| `Makefile` | Theos build configuration (rootless, `arm64` / `arm64e`, SDK 16.5, iOS 15.0 deployment target) and ABI check |
| `control` | Debian package metadata |
| `YarimasuneSugi.plist` | MobileSubstrate filter targeting `com.apple.springboard` |
| `src/Tweak.x` | Logos hooks for `SBHomeScreenViewController`, `SBHomeScreenController`, and `SBIconController` |
| `src/YSController.h` / `.m` | Darwin preference observation, palette caching, and top-level playback coordination |
| `src/YSHomeScreenBridge.h` / `.m` | Long-press recognition and touch filtering, editing-mode exit, Home Screen / Dock / status bar suppression & restoration, and error toasts |
| `src/YSVideoSession.h` / `.m` | Video track validation, `AVAudioSession` activation/restoration, and `AVPlayer` / `AVPlayerItemVideoOutput` + `CADisplayLink` frame delivery |
| `src/YSIconLibrary.h` / `.m` | App icon collection across all installed apps, blank/duplicate filtering, and caching |
| `src/YSIconPalette.h` / `.m` | Per-icon average color computation and color-to-icon lookup table |
| `src/YSMosaicView.h` / `.m` | Transform-aware grid mapping, per-cell frame color averaging, and `CALayer` updates |
| `src/YSPrivate.h` / `YSShared.h` / `YSLog.h` | Private SpringBoard declarations, shared preference/video helpers, and unified logging |
| `prefs/` | PreferenceLoader bundle; `YSPercentSliderCell.m` implements the 5%-step slider displaying `NN%` |
| `scripts/check_abi.py` | Pre-packaging script that verifies dylib and preference bundle ABI slices |

## Notes

On iOS versions other than 17.0 or on other jailbreak environments, differences in private SpringBoard classes may prevent the tweak from working. Audio plays according to the device's current volume level, so check your volume before triggering playback. Videos imported from Photos are copied into the tweak's directory, so longer videos consume additional storage.

## License

[MIT License](LICENSE)
