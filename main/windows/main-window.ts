import * as fs from "fs";
import * as path from "path";
import { fileURLToPath } from "url";

import { BrowserWindow, logger } from "@glaze/core/backend";

import { getPreloadPath, getWindowUrl } from "./window-paths.js";

const currentFilePath = fileURLToPath(import.meta.url);
const currentDirPath = path.dirname(currentFilePath);

let mainWindow: BrowserWindow | null = null;

export function getMainWindow(): BrowserWindow | null {
  return mainWindow && !mainWindow.isDestroyed() ? mainWindow : null;
}

export async function createMainWindow(): Promise<void> {
  if (mainWindow && !mainWindow.isDestroyed()) {
    mainWindow.show();
    return;
  }

  // In production __dirname is build/main, so package.json sits two levels up.
  const packageJsonPath = path.join(currentDirPath, "..", "..", "package.json");
  let windowTitle = "Thermal Retro";

  try {
    if (fs.existsSync(packageJsonPath)) {
      const packageJson = JSON.parse(await fs.promises.readFile(packageJsonPath, "utf-8"));
      windowTitle = packageJson.productName || packageJson.appConfig?.displayName || windowTitle;
    }
  } catch {
    // Keep the default title.
  }

  mainWindow = new BrowserWindow({
    windowKey: "main",
    width: 1100,
    height: 800,
    minWidth: 680,
    minHeight: 520,
    title: windowTitle,
    show: false,
    webPreferences: {
      preload: getPreloadPath(),
    },
  });

  mainWindow.once("ready-to-show", () => mainWindow?.show());

  mainWindow.on("closed", () => {
    mainWindow = null;
  });

  const url = await getWindowUrl("main-window.html");
  logger.info("main", "Loading dashboard URL", { url });
  await mainWindow.loadURL(url);
}

export async function showMainWindow(): Promise<void> {
  if (mainWindow && !mainWindow.isDestroyed()) {
    mainWindow.show();
    mainWindow.focus();
    return;
  }
  await createMainWindow();
}
