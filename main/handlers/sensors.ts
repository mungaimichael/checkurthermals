/**
 * IPC surface for the metrics dashboard, the menu bar panel, and Settings.
 */

import { app, ipcMain, logger, nativeTheme } from "@glaze/core/backend";

import {
  getHistory,
  getLatestSample,
  getStaticInfo,
  getStatus,
  loadStaticInfo,
  restartSensorStream,
} from "../services/sensor-service.js";
import { applyFanSettings } from "../services/fan-control-service.js";
import { getSettings, updateSettings } from "../services/settings-service.js";
import { hidePanel, syncMenuBarWithSettings } from "../windows/menubar-panel.js";
import { showMainWindow } from "../windows/main-window.js";

export function registerSensorHandlers(): void {
  ipcMain.handle("sensors:bootstrap", async () => ({
    info: getStaticInfo() ?? (await loadStaticInfo()),
    settings: getSettings(),
    sample: getLatestSample(),
    history: getHistory(),
    status: getStatus(),
  }));

  ipcMain.handle("sensors:getSample", async () => getLatestSample());

  ipcMain.handle("sensors:getHistory", async () => getHistory());

  ipcMain.handle("settings:get", async () => getSettings());

  ipcMain.handle("settings:update", async (_event, patch: unknown) => {
    const previous = getSettings();
    const next = updateSettings(patch);

    if (next.intervalMs !== previous.intervalMs) {
      restartSensorStream(next.intervalMs);
    }
    if (next.appearance !== previous.appearance) {
      nativeTheme.themeSource = next.appearance;
    }
    if (next.showMenuBarIcon !== previous.showMenuBarIcon) {
      await syncMenuBarWithSettings();
    }
    if (
      next.fanMode !== previous.fanMode ||
      next.fanManualPercent !== previous.fanManualPercent ||
      next.fanCurve !== previous.fanCurve
    ) {
      applyFanSettings();
    }

    return next;
  });

  ipcMain.handle("window:showMain", async () => {
    hidePanel();
    await showMainWindow();
  });

  ipcMain.handle("menubar:hidePanel", async () => {
    hidePanel();
  });

  ipcMain.handle("app:quitApp", async () => {
    logger.info("handlers", "Quit requested from menu bar panel");
    app.quit();
  });
}
