# Pier Client (macOS & iOS)

Native **macOS (`AppKit`)** and **iOS (`UIKit` Liquid Glass)** clients for **AI Pier**, sharing networking, models, assets, and the `agy-panel` Pier plugin.

## Structure

```text
|-- Pier/                 # iOS client + shared Models, Services, Assets
|-- PierMac/              # Native macOS AppKit client
|-- plugins/agy-panel/    # Pier plugin for Side Questions, Sub-agents & Artifacts
|-- scripts/              # Project generation, macOS & iOS device install scripts
`-- project.yml           # XcodeGen specification (macOS 14+ & iOS 26+)
```

## Build & Run

### Requirements
- macOS 14.0+ / Xcode 16+
- [`xcodegen`](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)

### macOS (`PierMac`)
```bash
bash scripts/install_mac.sh
open /Applications/Pier.app
```

### iOS (`Pier`)
1. Generate `Pier.xcodeproj`:
   ```bash
   xcodegen generate
   python3 scripts/fix_icon_filetype.py
   ```
2. Open `Pier.xcodeproj` in Xcode, select your Apple Development Team under **Signing & Capabilities**, or deploy from CLI:
   ```bash
   PIER_IOS_DEVICE_UDID=<YOUR_DEVICE_UDID> bash scripts/install_device.sh
   ```
