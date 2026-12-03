# Mac Notch — Dynamic Island for macOS

> **A polished, native macOS utility that transforms your notch (or adds a floating pill on non-notch Macs) into a fast, useful Dynamic Island.**

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-brightgreen)
![Swift 5.9](https://img.shields.io/badge/Swift-5.9-orange)
![SwiftUI](https://img.shields.io/badge/UI-SwiftUI-blue)
![License: MIT](https://img.shields.io/badge/License-MIT-yellow)

> [!IMPORTANT]
> **Installed Mac Notch before it had automatic updates?** Your copy can't check for updates yet. Update it once by running these two commands in the folder you cloned it into:
>
> ```bash
> git pull
> ```
>
> ```bash
> ./build_and_run.sh
> ```
>
> After that, Mac Notch tells you when a new version is out and installs it for you. See [Updating](#updating).

---

## Screenshots

> _Build and run to see the app in action. Screenshots will appear here._

---

## Requirements

| Requirement | Minimum |
|---|---|
| macOS | 14.0 Sonoma |
| Xcode | 15.0 |
| Swift | 5.9 |
| Mac model | Any — notch detected automatically |

---

## Build & Run

### Quick Start (One Command)
Run the automated build-and-run script right from Terminal:
```bash
./build_and_run.sh
```
This script compiles the native Swift binary, packages it into `build/MacNotch.app` with all resources and plists, and immediately launches it.

### Updating
Apps built with `build_and_run.sh` check GitHub for new commits on `main` (shortly after launch, then about twice a day). When an update is available you get a notification, and **Install Update** appears in the menu bar icon's menu and in Settings → Updates. Installing runs `git pull --ff-only` from this repository in the folder you built from, then `build_and_run.sh`, which relaunches the new version. Progress is logged to `~/Library/Logs/MacNotch/update.log`.

To update by hand instead:
```bash
git pull
./build_and_run.sh
```
Builds made from Xcode don't check for updates. You can turn checks off in Settings → Updates.

### Option 1: Xcode
```bash
# 1. Open the project
open MacNotch.xcodeproj

# 2. Select the MacNotch scheme and your Mac as the destination
# 3. Press ⌘R to build and run
```

### Option 2: Command Line (xcodebuild)
```bash
xcodebuild -project MacNotch.xcodeproj \
           -scheme MacNotch \
           -configuration Debug \
           -destination 'platform=macOS' \
           build
```

### Option 3: Swift Package Manager
```bash
# Open in Xcode as a Swift Package:
open Package.swift

# Or build via Swift CLI:
swift build
```

### First launch

1. The app runs as an **accessory** (no Dock icon by default).
2. A black pill appears at the **top centre** of your primary display — inside the notch on supported hardware, floating just below the menu bar on other Macs.
3. **Hover** over the pill or press **⌃⌥Space** (configurable) to expand the panel.
4. Open **Settings → Permissions** to grant each permission you want.

---

## Permissions Explained

Mac Notch follows a **strict opt-in model**: it requests a permission only when you enable the related feature.

| Permission | Feature | Why it's needed |
|---|---|---|
| **Accessibility** | Global hotkey, Command Palette | Required to register a CGEvent tap for ⌃⌥Space and to simulate paste (⌘V) from clipboard history. |
| **Camera** | Camera Mirror tab | AVFoundation capture session. Never recorded. |
| **Calendar** | Calendar / Agenda tab | EKEventStore read access to show today's events. |
| **Reminders** | To-do / Reminders integration | EKEventStore read/write for the Reminders list. |
| **Location (When In Use)** | Weather tab | Single-use CLLocationManager call to pass lat/lon to Open-Meteo. Your location is not stored or shared. |
| **Screen Recording** | Screenshot-to-shelf feature | CGPreflightScreenCaptureAccess — required by macOS for any screen capture. |
| **Apple Events** | Browser media and "Save to Notes" | Browser media reads browser Media Sessions and controls playback through AppleScript. Allow MacNotch under System Settings → Privacy & Security → Automation, and enable “Allow JavaScript from Apple Events” in Chrome/Chromium browsers (View → Developer) or Safari (Develop). |

---

## Feature Status

### ✅ Implemented & Working

| Feature | Module | Notes |
|---|---|---|
| Notch / floating pill UI | `NotchWindowController`, `PillWindowController` | Auto-detected; pill on non-notch Macs |
| Hover + click expand/collapse | `NotchView`, `NotchViewModel` | 0.25 s hover delay prevents accidental opens |
| Fluid spring animations | `AnimationConstants` | Reduced-motion aware |
| Configurable panel size | Settings → Appearance | Width 400–900 pt, height 240–600 pt |
| **Music: Now Playing** | `MediaRemoteService`, `MusicView` | Spotify app via AppleScript; web players via browser Media Session API and audio/video elements. Browser scripting must be enabled. |
| **Music: Playback controls** | `MusicView` | Browser JavaScript, Spotify AppleScript, with system media keys as fallback |
| **Music: Artwork & scrubber** | `MusicView` | Smooth position interpolation |
| **Music: Audio output picker** | `AudioService`, `MusicView` | CoreAudio device enumeration |
| **Collapsed indicators** | `CollapsedView` | Music bars, timer, battery, keep-awake |
| **Clipboard: Text/URL/email/color/image/file** | `ClipboardStore` | NSPasteboard polling at 0.5 Hz |
| **Clipboard: Pin & survive limit** | `ClipboardStore` | Pinned items exempt from history cap |
| **Clipboard: Smart kind detection** | `ClipboardStore` | URL, email, hex color auto-detected |
| **Clipboard: Transient/concealed markers** | `ClipboardStore` | Respects 1Password and other managers |
| **Clipboard: Ignored apps** | `ClipboardStore` | Configurable bundle-ID list |
| **Clipboard: Paste-on-tap** | `ClipboardStore` | CGEvent ⌘V simulation (needs Accessibility) |
| **Clipboard: Persistence** | `ClipboardStore` | JSON in `~/Library/Application Support/MacNotch/` |
| **File Shelf: Drag-in / drag-out** | `ShelfView`, `ShelfStore` | UTType.fileURL drop target |
| **File Shelf: Context menu** | `ShelfView` | Open, Reveal in Finder, Remove |
| **File Shelf: Screenshot auto-stage** | `ShelfStore` | FSEvents watch on ~/Desktop |
| **File Shelf: Download auto-stage** | `ShelfStore` | FSEvents watch on ~/Downloads |
| **Timer: Countdown** | `TimerViewModel` | Local notification on completion |
| **Timer: Stopwatch** | `TimerViewModel` | 0.1 s precision |
| **Timer: Pomodoro** | `TimerViewModel` | Phase cycling, round count |
| **Timer: Session history** | `TimerViewModel` | In-memory list |
| **Timer: Collapsed indicator** | `CollapsedView` | Live countdown in pill |
| **Calendar: Today's agenda** | `CalendarService`, `CalendarView` | EKEventStore |
| **Calendar: Next-event banner** | `CalendarView` | Time-until display |
| **Calendar: Meeting link join** | `CalendarView` | Google Meet, Zoom, Teams regex |
| **System: CPU gauge** | `SystemStatsService` | `host_statistics` sysctl |
| **System: Memory gauge** | `SystemStatsService` | `vm_statistics64` |
| **System: Battery** | `SystemStatsService` | IOKit Power Sources |
| **System: Volume slider** | `AudioService`, `SystemView` | CoreAudio |
| **System: Keep Awake** | `KeepAwakeService` | IOPMAssertion; optional duration |
| **System: USB drive eject** | `SystemView` | `NSWorkspace.unmountAndEjectDevice` |
| **Notes: Quick note** | `NotesView` | Save to Apple Notes via AppleScript |
| **Weather: Open-Meteo** | `WeatherService`, `WeatherView` | Free API, no key, attribution shown |
| **GitHub: PR list** | `GitHubService`, `GitHubView` | GitHub REST API v3 |
| **Camera: Mirror** | `CameraView`, `CameraViewModel` | Multi-device picker |
| **App Launcher** | `LauncherView` | Running apps + /Applications scan |
| **Command Palette** | `CommandPalette` | Search button in the panel, status-bar menu, or ⌘⇧P; searches tabs, actions, running apps, and calculations |
| **Global Hotkey** | `GlobalHotKeyService` | CGEvent tap (needs Accessibility) |
| **Double-modifier knock** | `GlobalHotKeyService` | Double right-shift |
| **Settings: Full panel** | `SettingsView` | General, Features, Appearance, Permissions, About |
| **Launch at Login** | `SettingsView` | `SMAppService.mainApp` (macOS 13+) |
| **Status bar item** | `AppDelegate` | Keep-Awake toggle, quick open, Settings |
| **Custom volume HUD replacement** | `GlobalHotKeyService`, `AudioService`, `HUDService` | Intercepts volume and mute keys with Accessibility permission; applies changes through CoreAudio |
| **Permission graceful degradation** | All modules | Permission prompt → denied view |
| **Reduced-motion support** | `AnimationConstants`, `NotchView` | `accessibilityReduceMotion` |
| **Localization (strings)** | `Localizable.strings` | English base; add more locales |
| **Unit tests** | `MacNotchTests` | Clipboard, Timer, NotchDetector, WeatherData |

---

### ⚠️ Partial / Limited

| Feature | Status | Limitation |
|---|---|---|
| **Time-synced lyrics** | Not implemented | No public macOS API provides time-synced lyrics. Apple Music lyrics require private entitlements. |
| **Per-app volume mixer** | Per-player volume only | Now Playing has a volume slider for the playing player (Spotify or the browser tab) that leaves the Mac's volume alone. A full mixer for every app is possible on macOS 14.2+ with Core Audio process taps, but needs the System Audio Recording permission and isn't built yet. |
| **AirPods battery** | Not implemented | AirPods battery level is not available via public APIs on macOS. |
| **OCR search in clipboard** | Not implemented | Could be added using VisionKit (`VNRecognizeTextRequest`) in a future update. |
| **Tracking-link cleanup** | Not implemented | Would require a maintained pattern list; add as an opt-in future feature. |
| **Apple Reminders integration** | UI stub | EKEventStore access; full CRUD UI not yet built. |
| **Todoist** | Not implemented | Requires Todoist API key; opt-in network feature. |
| **Apple Shortcuts launcher** | Not implemented | `NSXPCConnection` to Shortcuts is private. Use URL scheme `shortcuts://run-shortcut?name=…` as a workaround (planned). |
| **HomeKit** | Not implemented | Requires Apple developer entitlement `com.apple.developer.homekit` which needs App Store distribution. |
| **AI usage tracking** | Not implemented | Would parse local log files; add as opt-in with explicit user consent. |
| **Stocks watchlist** | Not implemented | Planned; Yahoo Finance public endpoint or Alpha Vantage (free tier). |
| **Homebrew update indicator** | Not implemented | Would shell out to `brew outdated`; planned. |
| **Teleprompter** | Not implemented | Planned in a future module. |
| **Text snippets** | Not implemented | Planned via command palette expansion. |
| **Translation** | Not implemented | macOS Translation framework (macOS 15+); will add conditionally. |
| **Emoji picker** | Not implemented | macOS has a built-in emoji picker (⌃⌘Space); a custom one is redundant. |
| **Keystroke HUD** | Not available | No key capture is performed; feature UI is not implemented. |
| **Window snapping** | Not available | Drag-to-notch detection and controls are not implemented. |
| **Keyboard cleaning lock** | Not implemented | Planned. |

---

### ❌ Not Possible / Documented Limitations

| Feature | Why it cannot be done |
|---|---|
| **Native HUD replacement coverage** | Volume and mute keys are intercepted only while the custom volume HUD is enabled and Accessibility permission is granted. Other volume controls may still trigger the native macOS HUD. Brightness key replacement is not enabled. |
| **Hide menu-bar icon** | Hiding *other apps'* menu-bar icons requires Accessibility scraping or private APIs. Mac Notch can hide its own icon by toggling `NSApplication.setActivationPolicy`. |
| **Face ID / secure camera unlock** | macOS does not have Face ID. Local Authentication (`LAContext`) supports Touch ID and Apple Watch unlock but not camera-based face unlock. Mac Notch does not implement this to avoid misleading users. |
| **True per-app volume** | Not exposed via public CoreAudio APIs on macOS. |
| **AirPods battery in menu bar** | No public IOBluetooth or CoreBluetooth API exposes AirPods battery. |
| **Private API access** | Mac Notch explicitly does not use private APIs, private entitlements, or disabled security protections. |

---

## Architecture Overview

```
MacNotch/
├── App/
│   ├── MacNotchApp.swift        # @main, Settings scene
│   ├── AppDelegate.swift        # Window bootstrap, status item, hotkey init
│   └── AppState.swift           # Global @Published state, UserDefaults persistence
├── Core/
│   ├── NotchDetector.swift      # Screen.safeAreaInsets notch detection
│   ├── NotchWindowController.swift  # Borderless NSPanel above menu bar
│   ├── PillWindowController.swift   # Floating pill for non-notch Macs
│   └── PermissionManager.swift  # Centralised AVFoundation / EK permission requests
├── UI/
│   ├── AnimationConstants.swift # Spring params; reduced-motion support
│   ├── NotchView.swift          # Root SwiftUI pill; hover/click expand
│   ├── CollapsedView.swift      # Compact indicators
│   └── ExpandedView.swift       # Tab bar + module switcher
├── Modules/                     # Each feature is self-contained
│   ├── Music/MusicView.swift
│   ├── Clipboard/{Store,View}.swift
│   ├── Shelf/ShelfView.swift
│   ├── Timers/TimersView.swift
│   ├── Calendar/CalendarView.swift
│   ├── System/SystemView.swift
│   ├── Notes/NotesView.swift
│   ├── Weather/WeatherView.swift
│   ├── GitHub/GitHubView.swift
│   ├── CommandPalette/CommandPalette.swift
│   ├── Launcher/LauncherView.swift
│   ├── Camera/CameraView.swift
│   └── Settings/SettingsView.swift
├── Services/                    # System-level singletons
│   ├── MediaRemoteService.swift # Browser Media Session + Spotify AppleScript
│   ├── AudioService.swift       # CoreAudio device switch + volume
│   ├── KeepAwakeService.swift   # IOPMAssertion
│   ├── GlobalHotKeyService.swift # CGEvent tap
│   ├── SystemStatsService.swift # sysctl CPU/RAM + IOKit battery
│   └── HUDService.swift         # Custom overlay HUD
└── Resources/
    ├── Info.plist
    ├── Assets.xcassets
    └── Localizable.strings
```

---

## Privacy

- **All clipboard, notes, and shelf data is stored on-device only** in `~/Library/Application Support/MacNotch/`.
- Weather uses [Open-Meteo](https://open-meteo.com) — open source, GDPR-compliant, no API key, no tracking.
- GitHub integration stores the user-provided PAT in the macOS Keychain and sends it only to `api.github.com` when fetching pull requests.
- Update checks ask `api.github.com` whether this repository has new commits. Nothing about you or your Mac is sent, and checks can be turned off in Settings.
- No analytics, crash reporting, or telemetry of any kind.

---

## Contributing

1. Fork and clone.
2. Each feature lives in its own module folder — add new ones without touching existing files.
3. Run the test suite: `⌘U` in Xcode or `xcodebuild test -scheme MacNotch`.
4. Document any new permission in `Info.plist`, `PermissionManager.swift`, and this README.
5. If a feature is blocked by a macOS API limitation, document it in the "Not Possible" table above rather than using a workaround.

---

## License

MIT — see [LICENSE](LICENSE).

---

## Acknowledgements

- [Open-Meteo](https://open-meteo.com) — free, open-source weather API
- Apple's SwiftUI, MediaPlayer, EventKit, CoreAudio, IOKit, and AVFoundation frameworks
