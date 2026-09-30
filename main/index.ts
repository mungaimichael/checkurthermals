// Main process entry point - Node.js backend for Glaze app
//
// The glaze CLI runtime automatically handles all framework wiring (IPC server,
// native bridge, lifecycle, signal handlers) before this file runs.

import { app, Menu, nativeTheme, logger, initDevToolsButtonState } from "@glaze/core/backend";

import { registerHandlers } from "./handlers/index.js";
import { createMainWindow, getMainWindow, showMainWindow } from "./windows/main-window.js";
import { destroyMenuBar, initMenuBar } from "./windows/menubar-panel.js";
import { openSettingsWindow } from "./windows/settings-window.js";
import { initFanControl, shutdownFanControl } from "./services/fan-control-service.js";
import { loadStaticInfo, startSensorStream, stopSensorStream } from "./services/sensor-service.js";
import { getSettings } from "./services/settings-service.js";

// ── IPC Handlers ──────────────────────────────────────────────────────
// ipcMain is already wired to the IPC server by the runtime bootstrap.
registerHandlers();

// ── Application menu ──────────────────────────────────────────────────
async function setupApplicationMenu() {
  await initDevToolsButtonState();
  const menu = Menu.buildFromTemplate([
    {
      label: "App",
      submenu: [
        { role: "about" },
        { type: "separator" },
        {
          label: "Settings…",
          icon: "gearshape",
          accelerator: "Command+,",
          click: async () => await openSettingsWindow(),
        },
        { type: "separator" },
        { role: "services" },
        { type: "separator" },
        { role: "hide" },
        { role: "hideOthers" },
        { role: "unhide" },
        { type: "separator" },
        { role: "quit" },
      ],
    },
    { role: "fileMenu" },
    { role: "editMenu" },
    { role: "viewMenu" },
    { role: "windowMenu" },
  ]);
  Menu.setApplicationMenu(menu);
}

// ── Lifecycle events ──────────────────────────────────────────────────
app.on("window-all-closed", () => {
  // The menu bar readout keeps running after the dashboard is closed.
});

app.on("activate", (hasVisibleWindows) => {
  if (!hasVisibleWindows && !getMainWindow()) {
    void showMainWindow();
  }
});

app.on("before-quit", () => {
  logger.info("main", "App before-quit, returning fans to macOS and stopping sensor stream");
  shutdownFanControl();
  stopSensorStream();
  destroyMenuBar();
});

// ── App ready ─────────────────────────────────────────────────────────
app.whenReady().then(async () => {
  // Appearance is an app preference (light by default) rather than always following the system.
  nativeTheme.themeSource = getSettings().appearance;

  await setupApplicationMenu();

  createMainWindow().catch((error) => {
    logger.error("main", "Failed to create main window", error);
  });

  await initMenuBar();

  void loadStaticInfo();
  startSensorStream(getSettings().intervalMs);
  void initFanControl();
});
