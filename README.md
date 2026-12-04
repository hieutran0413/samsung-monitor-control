# Samsung Monitor Control

Control the hardware backlight, audio, and picture settings of a Samsung ViewFinity S9 from the macOS menu bar. If you use additional DDC/CI displays, you can adjust their supported controls from the same app.

[Download Samsung Monitor Control 2.1.0 for Apple silicon](https://github.com/hieutran0413/samsung-monitor-control/releases/download/v2.1.0/Samsung-Monitor-Control-2.1.0-macOS-arm64.zip)

## Screenshots

<img src="docs/images/menu-bar.png" alt="Menu bar panel with shared brightness and volume sliders and Samsung remote controls" width="382">

<img src="docs/images/display-settings.png" alt="Display settings with individual brightness controls for a Samsung ViewFinity S9 and an LG UltraFine" width="800">

*App interface shown with sample display data.*

## Install and pair your S9

The downloadable build requires **macOS 14 or later**, an **Apple silicon Mac**, and `/usr/bin/python3`. If macOS prompts you to install the Command Line Tools when you run `/usr/bin/python3 --version`, complete that installation first.

1. Unzip the download, move **Samsung Monitor Control.app** to **Applications**, and open it. The app lives in the menu bar.
2. Connect your Mac and S9 to the same local network. On the S9, open **All Settings → Connection → Network → Expert Settings** and enable **IP Remote** and **Power On with Mobile**.
3. Find the S9’s address under **Network Status → IP Settings**. Keep the display on the Mac’s video input so you can see the pairing prompt.
4. In the app, open **Cài đặt → Kết nối** (Settings → Connection), enter the S9’s IP address, and click **Ghép nối** (Pair). Choose **Allow** on the display when prompted. Grant local-network access if macOS asks.

The downloadable app is an ad-hoc-signed, unnotarized build. macOS may block the first launch. The app interface uses Vietnamese labels.

## Everyday controls

| What you want to do | Where to go |
| --- | --- |
| Set brightness or volume across available displays | Use the two sliders in the menu bar. When displays have different levels, `≈` marks the current average. Dragging sets a common percentage. |
| Adjust each display separately | Use the arrows beside the sliders or **Từng màn hình** (Individual displays) to open per-display controls inside the menu bar panel. |
| Adjust the S9’s picture | Open **Hình ảnh S9** (S9 Picture) to select a color space, change Game Mode, or fine-tune contrast, color, sharpness, tint, and black level. The app remembers a confirmed sharpness setting for the paired S9 and restores it after Mac wake or cable reconnect. |
| Control the S9 remotely | Open **Remote** from the menu bar. The optional keyboard controls are active while Remote is open. The menu bar also offers a sharpness refresh and a power-off action with confirmation. Use the physical remote to turn the S9 back on. |
| Use the Mac’s brightness and media keys | Enable them under **Phím tắt** (Shortcuts) and grant Accessibility permission when prompted. Use F1/F2 for brightness, F10 for mute, and F11/F12 for volume. The keys target the supported display under the pointer and remain available when the app window is closed. |
| Disconnect or recover a DDC display | Open **Màn hình đã ngắt** (Disconnected displays) in the menu bar panel to reconnect. Use **Màn hình** (Displays) in Settings to disconnect. |

The S9 uses Samsung IP Control over the local network. Additional displays use DDC/CI. Brightness and volume availability depend on the display, cable, and adapter. The S9’s picture settings, remote, and audio output selection are specific to the Samsung connection.

## Troubleshooting

- **The pairing prompt does not appear.** Check the IP address and the S9’s network settings. Switch the S9 back to the Mac input, then pair again.
- **The app cannot reach the S9.** Check that both devices are on the same network. If macOS shows a Local Network permission for the app, verify it under **System Settings → Privacy & Security → Local Network**. If the S9’s address changed, update it under **Kết nối** and pair again.
- **A DDC control is missing.** Check the display’s DDC/CI setting and try refreshing from **Cài đặt**. The app shows controls only when it can read the corresponding capability.

## BetterDisplay integration

With BetterDisplay running, Samsung Monitor Control leaves brightness, volume, and mute controls and keyboard events to BetterDisplay. When BetterDisplay quits, the app reads the current hardware settings and applies any first key press received during that refresh. To use Samsung Monitor Control for those controls while BetterDisplay is running, enable **Ghi đè BetterDisplay** (Override BetterDisplay) under **Cài đặt → Phím tắt** (Settings → Shortcuts).

To let BetterDisplay Pro control the S9’s hardware backlight, copy the set and get commands from the **BetterDisplay** section on the same page. Paste them into the S9’s hardware brightness Shell Script control integration in BetterDisplay. Use multiplier **50** and format `%.0f`, and enable the get action to read back the current brightness.

The menu bar agent keeps shortcuts available while the interface is closed. macOS Accessibility permission and the current keyboard listener status are shown separately on the Shortcuts page.

## CLI

The Python CLI can pair with the S9 and control it independently:

```sh
python3 samsung_ipc.py pair 192.168.1.40  # Replace with your display's IP
python3 samsung_ipc.py status
python3 samsung_ipc.py set 35             # Hardware backlight scale of 0–50
python3 samsung_ipc.py volume 60          # Volume scale of 0–100
python3 samsung_ipc.py --help
```

See the [BetterDisplay integration guide](docs/guides/BETTERDISPLAY_INTEGRATION.md) for script setup and the [pairing guide](docs/guides/PAIRING_AND_TOKENS.md) for pairing and token storage.

## Build from source

Use macOS 14 or later and Swift 6 or later. Check out [SettingsDesignKit](https://github.com/hieutran0413/SettingsDesignKit) next to this repository, or set `SETTINGS_DESIGN_KIT_PATH` to its local path.

```sh
./build.sh --build-only  # Creates build/Samsung Monitor Control.app
./build.sh              # Builds, installs in /Applications, and launches
```

The build bundles SettingsDesignKit resources and the `m1ddc` helper. It uses an available Apple Development identity or an ad-hoc signature. Set `CODE_SIGN_IDENTITY` to override that choice.

```sh
python3 -m unittest discover -s tests -v
```
