# CheckUrThermals

A native macOS app that shows what your Apple silicon Mac's chip is doing, live: temperatures, power draw, clock speeds, fans and thermal throttling. It reports the same numbers as `sudo powermetrics` without asking for a password, keeps a live readout in the menu bar, and can optionally run your fans at a fixed speed or on a temperature curve.

![Dashboard](docs/screenshots/dashboard.png)

<p align="center">
  <img src="docs/screenshots/light.png" alt="Dashboard in light appearance" width="49%">
  <img src="docs/screenshots/dark.png" alt="Dashboard in dark appearance" width="49%">
</p>

<p align="center"><sub>Light and dark appearance. Choose System, Light or Dark in Settings.</sub></p>

## What it shows

- **Temperatures:** CPU and GPU dials, the hottest core, and every thermal sensor on the chip.
- **Power:** package, CPU, GPU, Neural Engine and memory power, in watts.
- **Clocks and load:** per-cluster frequency, per-core load, and whether the P-cores or GPU are being held back.
- **Throttling:** macOS thermal pressure level (the same value powermetrics reports), thermal state, Low Power Mode and time spent throttled.
- **Fans:** rpm, min, max and target for each fan. Leave them on Automatic, set a fixed Manual speed, or draw a temperature Curve (Quiet, Balanced and Cool presets).
- **Also:** memory, battery, disk and network activity.
- **Menu bar:** a live readout next to the clock, with your choice of metric, and a dropdown panel with mini dials.
- **Widget:** a small or medium widget for the desktop or Notification Center with CPU and GPU temperature dials, power, fans and thermal pressure.

## Install

CheckUrThermals needs a Mac with Apple silicon (M1 or later) running macOS 14 Sonoma or later.

### Download

1. Download `CheckUrThermals-<version>-arm64.dmg` from the [latest release](https://github.com/mungaimichael/checkurthermals/releases/latest).
2. Open it and drag **CheckUrThermals** onto **Applications**.
3. Open CheckUrThermals from Applications.

The app isn't notarized by Apple yet, so macOS blocks the first open with "Apple could not verify…". Click **Done**, then go to **System Settings → Privacy & Security**, scroll down, click **Open Anyway** next to CheckUrThermals and confirm. You only need to do this once. Or allow it from Terminal:

```sh
xattr -dr com.apple.quarantine /Applications/CheckUrThermals.app
```

### Build from source

You need Git and a Swift toolchain: Xcode 15 or later, or just the Command Line Tools:

```sh
xcode-select --install
```

Then:

```sh
git clone https://github.com/mungaimichael/checkurthermals.git
cd checkurthermals
./scripts/build-app.sh --install
```

This builds a release version, copies `CheckUrThermals.app` to `/Applications` and opens it. The first build takes a minute or two.

To build without installing, run `./scripts/build-app.sh` on its own. The app lands in `build/CheckUrThermals.app`, and you can open it from there.

The script signs the app ad hoc for the Mac it was built on, so it opens without a warning. To give the app to someone else, send them the DMG instead (see [Making a release](#making-a-release)).

### First launch

- A welcome screen explains what the app reads. Monitoring needs no permissions.
- Closing the dashboard doesn't quit the app: it leaves the Dock and keeps running in the menu bar, with the readout and fan control still working. Reopen the dashboard from the menu bar panel (**Open Dashboard**) or by opening the app again from Spotlight or Launchpad. Quit from the panel.
- If you turn off the menu bar readout in Settings, the app stays in the Dock instead, so there's always a way back in.
- To save energy, the app only reads at your chosen interval while the dashboard, Settings or the menu bar panel is on screen. The rest of the time it reads every 3 seconds and skips the dashboard-only counters, which is plenty for the menu bar readout, the widget and fan control.
- Fan control is optional. The welcome screen offers **Install Helper…**, or you can do it later in **Settings → Fan control**. See [Permissions](#permissions).

### Widget

Right-click the desktop, choose **Edit Widgets…**, search for **CheckUrThermals**, and drag the **Thermals** widget onto the desktop or into Notification Center. It comes in small (CPU dial, GPU temperature and fans) and medium (CPU and GPU dials, power, fans and thermal pressure).

The widget shows what the app reads, so the app needs to be running (it lives in the menu bar). macOS doesn't let widgets update live: the app asks for a refresh when a reading changes noticeably, at most every couple of minutes, and macOS may space refreshes out further. The medium widget shows the time of its reading. If the app has quit, the dials fade and show when the reading was taken.

In full colour the widget follows the app's **Appearance** setting (System, Light or Dark), and its background takes a soft tint from the hottest reading: blue while cool, purple when warm, red when hot. While you're working in an app, macOS dims desktop widgets to grey so they blend into the wallpaper, and draws that dimmed look itself to match the desktop. To keep widgets in colour all the time, open **System Settings → Desktop & Dock** and set **Widget style** to **Full-color**.

### Update

Download the newest DMG and drag the app into Applications again, replacing the old copy. If you built from source:

```sh
cd checkurthermals
git pull
./scripts/build-app.sh --install
```

If an update changes the fan helper, the app shows **Update Helper…** in Settings.

### Uninstall

1. If you installed the fan helper, remove it in **Settings → Fan control → Remove Helper…**, or with the commands under [Permissions](#permissions).
2. Quit the app and delete `/Applications/CheckUrThermals.app`.
3. To also clear its settings, run `defaults delete app.checkurthermals`.

## Permissions

- **Monitoring needs no permissions.** No password, and no Accessibility, Screen Recording or Full Disk Access prompts.
- **Fan control asks for your administrator password once**, when you click **Install Helper…**. You can skip it and still use everything else. It installs a small helper service:
  - `/Library/PrivilegedHelperTools/app.checkurthermals.fanhelper`
  - `/Library/LaunchDaemons/app.checkurthermals.fanhelper.plist`
  - a socket at `/var/run/app.checkurthermals.fanhelper.sock` that only your user account can use

  macOS may show a "Background Items Added" notice. The helper is listed under **System Settings → General → Login Items & Extensions**, and fan control stops working if you switch it off there.
- **The fans are never left pinned.** The helper hands them back to macOS whenever the app quits, crashes or stops talking to it for 15 seconds. At 95 °C and above, the fans run at full speed regardless of your curve.
- **To remove the helper by hand:**

  ```sh
  sudo launchctl bootout system/app.checkurthermals.fanhelper
  sudo rm -f /Library/LaunchDaemons/app.checkurthermals.fanhelper.plist \
    /Library/PrivilegedHelperTools/app.checkurthermals.fanhelper
  ```

## Troubleshooting

- **`xcrun: error: invalid active developer path` or `swift: command not found`:** install the Command Line Tools with `xcode-select --install`, then run the build again.
- **The build fails with a Swift tools or SDK version error:** the package needs Swift 5.9 and the macOS 14 SDK or later. Update Xcode or the Command Line Tools in Software Update.
- **No readout in the menu bar:** check **Settings → Menu bar → Show in menu bar**. On Macs with a notch, a full menu bar can hide it behind the camera housing; choosing **Icon only** as the readout takes up less space.
- **The fan helper shows "Not responding":** click **Reinstall Helper…** in Settings, and make sure it's allowed under **Login Items & Extensions**. Its log is at `/Library/Logs/app.checkurthermals.fanhelper.log`.
- **The widget isn't in the widget gallery:** the app has to be in `/Applications` and opened at least once. Check that macOS has registered the widget:

  ```sh
  pluginkit -m -v -p com.apple.widgetkit-extension | grep -i checkurthermals
  ```

  If nothing is listed, register it by hand, then reopen the widget gallery:

  ```sh
  pluginkit -a /Applications/CheckUrThermals.app/Contents/PlugIns/CheckUrThermalsWidget.appex
  ```
- **The widget says "Open CheckUrThermals to see live readings":** the app hasn't written a reading yet, or isn't running. Open it and give it about ten seconds. The readings are handed over in `~/Library/Application Support/CheckUrThermals/widget-snapshot.json`.

## How it works

```
ThermalSensors (Swift library)  ──samples──▶  SwiftUI app  ──socket──▶  fan helper (optional, root)
  HID sensors, IOReport, SMC,                 dashboard, menu bar         sets fan speeds
  system stats; no root needed                panel, settings
```

- **`Sources/ThermalSensors/`:** reads temperatures from the HID sensor hub, energy and clock counters from IOReport, fans from the SMC, and thermal pressure from macOS. None of this needs root.
- **`Sources/CheckUrThermals/`:** the app. It samples on a background queue, keeps the last 300 samples, stores settings, and draws the dashboard, the menu bar readout and panel, Settings and the first-run screens.
- **`Sources/FanHelper/`:** macOS only lets root change fan speeds, so this small helper runs as a LaunchDaemon. The app sends it target speeds over a local socket.
- **`Sources/Widget/`:** the WidgetKit extension, packaged inside the app as `Contents/PlugIns/CheckUrThermalsWidget.appex`. Widgets must run in the App Sandbox, so it can't read the sensors itself. Instead the app writes a small snapshot (`Sources/WidgetShared/`) to `~/Library/Application Support/CheckUrThermals/` every ten seconds, and the widget's sandbox is allowed to read that one folder.

## Development

Open `Package.swift` in Xcode and run the **CheckUrThermals** scheme, or build from the command line with `swift build`. Use `./scripts/build-app.sh` whenever you need a real `.app` bundle, for example to test the fan helper install.

```
Package.swift             Swift package: library, app, fan helper and widget
Sources/ThermalSensors/   hardware readers
Sources/CheckUrThermals/  SwiftUI app
Sources/FanHelper/        root fan daemon
Sources/Widget/           WidgetKit extension
Sources/WidgetShared/     the snapshot the app hands to the widget
Resources/                Info.plists, app icon, widget entitlements and the DMG background
scripts/build-app.sh      builds, signs and installs the .app
scripts/make-dmg.sh       packages the .app as a drag-to-install DMG
.github/workflows/        builds the DMG and publishes a release for version tags
docs/                     screenshots and plans
```

### Making a release

To build the DMG on your own Mac:

```sh
./scripts/make-dmg.sh
```

This builds the app and writes `build/CheckUrThermals-<version>-arm64.dmg`. The first run sets up [dmgbuild](https://github.com/dmgbuild/dmgbuild) in `build/.dmg-venv`; nothing is installed system-wide. The window layout is in `scripts/dmg-settings.py`, and the background art in `Resources/dmg/` is drawn by `scripts/dmg-background.py`.

To publish a release, bump `CFBundleShortVersionString` in `Resources/Info.plist`, commit, then push a matching tag:

```sh
git tag v2.0.0
git push origin v2.0.0
```

GitHub Actions builds the DMG on an Apple silicon Mac (stamping the tag's version into the app) and attaches it to a new GitHub Release with install notes. You can also run the **Release** workflow by hand from the Actions tab to get a test DMG without publishing anything.
