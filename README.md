# CheckUrThermals

A macOS menu bar app and dashboard that shows your Apple silicon Mac's temperatures, power draw, clock speeds, fans and thermal throttling live. It reports the same numbers as `sudo powermetrics` without asking for a password, and it can optionally run your fans on a manual speed or a custom curve.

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
- **Fans:** rpm, min, max and target for each fan. You can leave them on Automatic, set a fixed Manual speed, or draw a temperature Curve (Quiet, Balanced and Cool presets).
- **Also:** memory, battery, disk and network activity.
- **Menu bar:** a live readout next to the clock, with your choice of metric, and a dropdown panel with mini dials.

## How it works

```
native/sensors (Swift)  ──JSON lines──▶  main/ (backend)  ──IPC──▶  renderer/ (React UI)
  reads the hardware                     supervises the helper,     dashboard, menu bar
                                         history, settings, fans    panel, settings
```

- **`native/sensors/`:** a small Swift command-line helper bundled inside the app. It reads temperatures from the HID sensor hub, energy and clock counters from IOReport, fans from the SMC, and thermal pressure from macOS. It prints one JSON sample per interval. None of this needs root.
- **`main/`:** the TypeScript backend. It starts the helper and restarts it if it exits, keeps the last 300 samples, stores settings, and runs the menu bar item and windows.
- **`renderer/`:** the React + Tailwind interface: thermostat-style dials, sections, sparklines and the fan curve editor.
- **Fan control (optional):** macOS only lets root change fan speeds, so the same helper can be installed as a small background service (a LaunchDaemon). The app sends it target speeds over a local socket. If the app quits, crashes or stops talking to it for 15 seconds, the service hands the fans back to macOS. At 95 °C and above, fans run at full speed regardless of the curve.

The app is built with [Glaze](https://glaze.app), which provides the native window shell, menu bar support and build tooling.

## Permissions

- **Monitoring needs no permissions.** No password, and no Accessibility, Screen Recording or Full Disk Access prompts.
- **Fan control asks for your administrator password once**, when you click **Install Helper…**, either on the welcome screen shown at first launch or later in **Settings → Fan control**. You can skip it and still use everything else. That installs the helper service:
  - `/Library/PrivilegedHelperTools/app.checkurthermals.fanhelper`
  - `/Library/LaunchDaemons/app.checkurthermals.fanhelper.plist`
  - a socket at `/var/run/app.checkurthermals.fanhelper.sock` that only your user account can use

  macOS may show a "Background Items Added" notice. The service is listed under **System Settings → General → Login Items & Extensions**, and fan control stops working if you switch it off there.
- **To remove the helper**, use **Settings → Fan control → Remove Helper…**, or run:

  ```sh
  sudo launchctl bootout system/app.checkurthermals.fanhelper
  sudo rm -f /Library/LaunchDaemons/app.checkurthermals.fanhelper.plist \
    /Library/PrivilegedHelperTools/app.checkurthermals.fanhelper
  ```

## Requirements

- A Mac with Apple silicon (M1 or later) running macOS 13 or later
- [Glaze](https://glaze.app), installed and opened at least once
- Xcode 16.3 or later, opened once and selected:
  `sudo xcode-select -s /Applications/Xcode.app/Contents/Developer`

## Clone and run

Glaze builds projects from its projects folder, so clone into `~/Glaze/<AppName>/sources`:

```sh
git clone https://github.com/mungaimichael/checkurthermals.git ~/Glaze/CheckUrThermals/sources
cd ~/Glaze/CheckUrThermals/sources

sh ./glaze-node.sh --npm install         # install dependencies with Glaze's bundled Node
sh ./glaze-node.sh --npm run build       # build the Swift helper, backend and UI
sh ./glaze-node.sh --npm run repackage   # (re)create the .app in /Applications/Glaze
sh ./glaze-node.sh --npm run launch      # open it
```

If you have Node 24+ installed, `npm install` and `npm run build` / `repackage` / `launch` work the same way.

To hide Glaze's floating agent button, uncheck **View → Show Glaze Agent Button**.

## Project layout

```
native/sensors/     Swift helper: sensors, SMC, IOReport, fan daemon
main/               backend: services, IPC handlers, windows, menu bar
renderer/           UI: dashboard (main/), menu bar panel (panel/), settings/
docs/screenshots/   images used in this README
```
