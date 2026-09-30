/**
 * IPC for fan control. Modes, the manual percentage, and the curve are ordinary
 * settings (`settings:update`); these handlers cover the helper lifecycle.
 */

import { ipcMain } from "@glaze/core/backend";

import {
  getFanControlState,
  installFanHelper,
  uninstallFanHelper,
} from "../services/fan-control-service.js";

export function registerFanHandlers(): void {
  ipcMain.handle("fans:getState", async () => getFanControlState());

  ipcMain.handle("fans:installHelper", async () => installFanHelper());

  ipcMain.handle("fans:uninstallHelper", async () => uninstallFanHelper());
}
