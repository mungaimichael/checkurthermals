/**
 * Menu bar readout: a live tray title plus a compact dropdown panel anchored to
 * the tray item. Left and right click both toggle the panel; the panel hides on
 * blur so it behaves like a system menu.
 */

import { BrowserWindow, Tray, screen, logger } from "@glaze/core/backend";

import { getPreloadPath, getWindowUrl } from "./window-paths.js";
import { getSettings, type AppSettings } from "../services/settings-service.js";
import type { Sample } from "../services/sensor-service.js";

// Stable per-app GUID keeps the item's menu bar position across relaunches.
const TRAY_GUID = "5c7c1c0e-3f2b-4a55-9e3d-6a1f0b8c2d41";
const PANEL_WIDTH = 320;
const PANEL_HEIGHT = 560;
const PANEL_MARGIN = 8;

let tray: Tray | null = null;
let panel: BrowserWindow | null = null;
let lastTitle = "";

function celsiusTo(unit: AppSettings["temperatureUnit"], celsius: number): number {
  return unit === "F" ? celsius * 1.8 + 32 : celsius;
}

function formatReadout(sample: Sample, settings: AppSettings): string {
  const degree = settings.temperatureUnit === "F" ? "°F" : "°C";

  switch (settings.menuBarMetric) {
    case "cpuTemp": {
      const value = sample.temps.cpu;
      return value === undefined
        ? "--"
        : `${Math.round(celsiusTo(settings.temperatureUnit, value))}${degree}`;
    }
    case "maxTemp": {
      const value = sample.temps.max;
      return value === undefined
        ? "--"
        : `${Math.round(celsiusTo(settings.temperatureUnit, value))}${degree}`;
    }
    case "cpuUsage":
      return `${Math.round(sample.cpu.usage)}%`;
    case "cpuPower":
      return sample.power.cpu === null ? "--" : `${sample.power.cpu.toFixed(1)}W`;
    case "packagePower":
      return sample.power.package === null ? "--" : `${sample.power.package.toFixed(1)}W`;
    case "fanRpm": {
      if (sample.fans.length === 0) return "--";
      const rpm = Math.max(...sample.fans.map((fan) => fan.rpm));
      return rpm < 1 ? "Fans off" : `${Math.round(rpm)} rpm`;
    }
    case "memory": {
      if (sample.memory.total <= 0) return "--";
      return `${Math.round((sample.memory.used / sample.memory.total) * 100)}%`;
    }
    default:
      return "";
  }
}

export function updateTrayReadout(sample: Sample): void {
  if (!tray || tray.isDestroyed()) return;

  const settings = getSettings();
  const title = formatReadout(sample, settings);
  if (title === lastTitle) return;

  lastTitle = title;
  tray.setTitle(title, { fontType: "monospacedDigit" });
}

async function ensurePanel(): Promise<BrowserWindow> {
  if (panel && !panel.isDestroyed()) return panel;

  panel = new BrowserWindow({
    windowKey: "menubar-panel",
    width: PANEL_WIDTH,
    height: PANEL_HEIGHT,
    resizable: false,
    frame: true,
    titleBarStyle: "hidden",
    // Native popover material, like a system menu bar extra.
    backgroundColor: "#00000000",
    vibrancy: "popover",
    alwaysOnTop: true,
    skipTaskbar: true,
    hiddenInMissionControl: true,
    show: false,
    webPreferences: {
      preload: getPreloadPath(),
    },
  });

  panel.setWindowButtonVisibility(false);
  panel.setAlwaysOnTop(true, "floating");

  panel.on("blur", () => {
    if (panel && !panel.isDestroyed()) panel.hide();
  });

  panel.on("closed", () => {
    panel = null;
  });

  const url = await getWindowUrl("panel-window.html");
  logger.info("menubar", "Loading panel URL", { url });
  await panel.loadURL(url);

  return panel;
}

function positionPanel(window: BrowserWindow, bounds: { x: number; y: number; width: number; height: number }): void {
  const display = screen.getDisplayNearestPoint({ x: bounds.x, y: bounds.y });
  const workArea = display.workArea;

  const preferredX = Math.round(bounds.x + bounds.width / 2 - PANEL_WIDTH / 2);
  const minX = workArea.x + PANEL_MARGIN;
  const maxX = workArea.x + workArea.width - PANEL_WIDTH - PANEL_MARGIN;

  window.setBounds({
    x: Math.round(Math.max(minX, Math.min(preferredX, maxX))),
    y: Math.round(bounds.y + bounds.height + 4),
    width: PANEL_WIDTH,
    height: PANEL_HEIGHT,
  });
}

async function togglePanel(bounds: { x: number; y: number; width: number; height: number }): Promise<void> {
  const window = await ensurePanel();

  if (window.isVisible()) {
    window.hide();
    return;
  }

  positionPanel(window, bounds);
  window.show();
  window.focus();
}

export function hidePanel(): void {
  if (panel && !panel.isDestroyed()) panel.hide();
}

export async function initMenuBar(): Promise<void> {
  if (!getSettings().showMenuBarIcon) {
    destroyMenuBar();
    return;
  }
  if (tray && !tray.isDestroyed()) return;

  tray = new Tray("thermometer.medium", TRAY_GUID);
  tray.setToolTip("Thermal Retro");
  lastTitle = "";

  tray.on("click", (_event, bounds) => {
    void togglePanel(bounds);
  });
  tray.on("right-click", (_event, bounds) => {
    void togglePanel(bounds);
  });

  logger.info("menubar", "Menu bar item created");
}

export function destroyMenuBar(): void {
  if (panel && !panel.isDestroyed()) {
    panel.destroy();
    panel = null;
  }
  if (tray && !tray.isDestroyed()) {
    tray.destroy();
  }
  tray = null;
  lastTitle = "";
}

/** Re-applies the menu bar preference after settings change. */
export async function syncMenuBarWithSettings(): Promise<void> {
  const settings = getSettings();
  if (settings.showMenuBarIcon) {
    await initMenuBar();
    lastTitle = "";
  } else {
    destroyMenuBar();
  }
}
