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
export type FanMode = "auto" | "manual" | "curve";

/** One point of the fan curve: at `temp` °C, run at `percent` of each fan's min–max range. */
export interface FanCurvePoint {
  temp: number;
  percent: number;
}

export interface AppSettings {
  intervalMs: number;
  temperatureUnit: TemperatureUnit;
  appearance: Appearance;
  menuBarMetric: MenuBarMetric;
  showMenuBarIcon: boolean;
  fanMode: FanMode;
  fanManualPercent: number;
  fanCurve: FanCurvePoint[];
  /** Set once the first-run welcome and permission screens are dismissed. */
  onboardingComplete: boolean;
}

export const FAN_CURVE_POINTS = 5;
export const FAN_CURVE_MIN_TEMP = 30;
export const FAN_CURVE_MAX_TEMP = 100;
const FAN_CURVE_MIN_GAP = 2;

export const DEFAULT_FAN_CURVE: FanCurvePoint[] = [
  { temp: 40, percent: 0 },
  { temp: 55, percent: 20 },
  { temp: 70, percent: 45 },
  { temp: 80, percent: 70 },
  { temp: 90, percent: 100 },
];

export const DEFAULT_SETTINGS: AppSettings = {
  intervalMs: 1000,
  temperatureUnit: "C",
  appearance: "light",
  menuBarMetric: "cpuTemp",
  showMenuBarIcon: true,
  fanMode: "auto",
  fanManualPercent: 50,
  fanCurve: DEFAULT_FAN_CURVE,
  onboardingComplete: false,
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
const FAN_MODES: FanMode[] = ["auto", "manual", "curve"];

function clamp(value: number, low: number, high: number): number {
  return Math.min(high, Math.max(low, value));
}

/** Sorted, evenly spaced, never-decreasing curve, or null if the input isn't a curve. */
function coerceFanCurve(raw: unknown): FanCurvePoint[] | null {
  if (!Array.isArray(raw) || raw.length !== FAN_CURVE_POINTS) return null;

  const points: FanCurvePoint[] = [];
  for (const entry of raw) {
    if (typeof entry !== "object" || entry === null) return null;
    const { temp, percent } = entry as Record<string, unknown>;
    if (typeof temp !== "number" || typeof percent !== "number") return null;
    if (!Number.isFinite(temp) || !Number.isFinite(percent)) return null;
    points.push({
      temp: clamp(Math.round(temp), FAN_CURVE_MIN_TEMP, FAN_CURVE_MAX_TEMP),
      percent: clamp(Math.round(percent), 0, 100),
    });
  }

  points.sort((a, b) => a.temp - b.temp);
  for (let index = 1; index < points.length; index += 1) {
    points[index].temp = Math.max(points[index].temp, points[index - 1].temp + FAN_CURVE_MIN_GAP);
    points[index].percent = Math.max(points[index].percent, points[index - 1].percent);
  }
  if (points[points.length - 1].temp > FAN_CURVE_MAX_TEMP) return null;
  return points;
}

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
  if (FAN_MODES.includes(input.fanMode as FanMode)) next.fanMode = input.fanMode as FanMode;
  if (typeof input.fanManualPercent === "number" && Number.isFinite(input.fanManualPercent)) {
    next.fanManualPercent = clamp(Math.round(input.fanManualPercent), 0, 100);
  }
  if (typeof input.onboardingComplete === "boolean") {
    next.onboardingComplete = input.onboardingComplete;
  }
  if (input.fanCurve !== undefined) next.fanCurve = coerceFanCurve(input.fanCurve) ?? next.fanCurve;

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
