/**
 * Persisted app preferences.
 *
 * Stored as a single JSON file in Application Support so both the dashboard and
 * the menu bar panel read the same values, and every write is broadcast.
 */

import * as fs from "fs";
import * as path from "path";

import { app, ipcMain, logger } from "@glaze/core/backend";

export type TemperatureUnit = "C" | "F";
export type Appearance = "system" | "light" | "dark";
export type MenuBarMetric =
  | "none"
  | "cpuTemp"
  | "maxTemp"
  | "cpuUsage"
  | "cpuPower"
  | "packagePower"
  | "fanRpm"
  | "memory";

export interface AppSettings {
  intervalMs: number;
  temperatureUnit: TemperatureUnit;
  appearance: Appearance;
  menuBarMetric: MenuBarMetric;
  showMenuBarIcon: boolean;
}

export const DEFAULT_SETTINGS: AppSettings = {
  intervalMs: 1000,
  temperatureUnit: "C",
  appearance: "light",
  menuBarMetric: "cpuTemp",
  showMenuBarIcon: true,
};

const ALLOWED_INTERVALS = [500, 1000, 2000, 3000, 5000];
const TEMPERATURE_UNITS: TemperatureUnit[] = ["C", "F"];
const APPEARANCES: Appearance[] = ["system", "light", "dark"];
const MENU_BAR_METRICS: MenuBarMetric[] = [
  "none",
  "cpuTemp",
  "maxTemp",
  "cpuUsage",
  "cpuPower",
  "packagePower",
  "fanRpm",
  "memory",
];

let cached: AppSettings | null = null;

function settingsPath(): string {
  return path.join(app.getPath("userData"), "settings.json");
}

function coerce(raw: unknown, base: AppSettings): AppSettings {
  if (typeof raw !== "object" || raw === null) return { ...base };
  const input = raw as Record<string, unknown>;
  const next = { ...base };

  if (typeof input.intervalMs === "number" && ALLOWED_INTERVALS.includes(input.intervalMs)) {
    next.intervalMs = input.intervalMs;
  }
  if (TEMPERATURE_UNITS.includes(input.temperatureUnit as TemperatureUnit)) {
    next.temperatureUnit = input.temperatureUnit as TemperatureUnit;
  }
  if (APPEARANCES.includes(input.appearance as Appearance)) {
    next.appearance = input.appearance as Appearance;
  }
  if (MENU_BAR_METRICS.includes(input.menuBarMetric as MenuBarMetric)) {
    next.menuBarMetric = input.menuBarMetric as MenuBarMetric;
  }
  if (typeof input.showMenuBarIcon === "boolean") next.showMenuBarIcon = input.showMenuBarIcon;

  return next;
}

export function getSettings(): AppSettings {
  if (cached) return cached;

  try {
    const file = settingsPath();
    if (fs.existsSync(file)) {
      cached = coerce(JSON.parse(fs.readFileSync(file, "utf-8")), DEFAULT_SETTINGS);
      return cached;
    }
  } catch (error) {
    logger.warn("settings", `Could not read ${settingsPath()}, using defaults`, error);
  }

  cached = { ...DEFAULT_SETTINGS };
  return cached;
}

/** Merges a validated patch, persists it, and broadcasts the result. */
export function updateSettings(patch: unknown): AppSettings {
  const next = coerce(patch, getSettings());
  cached = next;

  try {
    fs.mkdirSync(path.dirname(settingsPath()), { recursive: true });
    fs.writeFileSync(settingsPath(), JSON.stringify(next, null, 2), "utf-8");
  } catch (error) {
    logger.error("settings", `Failed to write ${settingsPath()}`, error);
  }

  ipcMain.broadcast("settings:changed", next);
  return next;
}
