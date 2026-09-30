/**
 * Shared metric types, formatters, and the live sample subscription.
 *
 * The backend streams one `sensors:sample` broadcast per interval; this module
 * seeds from a single bootstrap invoke and then keeps state in sync.
 */

import { useEffect, useState } from "react";
import { useQuery } from "@tanstack/react-query";

export interface SensorReading {
  name: string;
  value: number;
  group: string;
}

export interface FanReading {
  name: string;
  rpm: number;
  minRpm: number;
  maxRpm: number;
  targetRpm: number | null;
  mode: string;
}

export interface ClusterReading {
  name: string;
  label: string;
  activeRatio: number;
  freqMHz: number | null;
  maxFreqMHz: number | null;
}

export type PressureLevel = "nominal" | "moderate" | "heavy" | "trapping" | "sleeping" | "unknown";

export interface ThrottleReading {
  pressureLevel: PressureLevel;
  thermalState: string;
  lowPowerMode: boolean;
}

export interface Sample {
  timestamp: number;
  intervalSeconds: number;
  sensors: SensorReading[];
  temps: Record<string, number>;
  fans: FanReading[];
  power: {
    cpu: number | null;
    gpu: number | null;
    ane: number | null;
    dram: number | null;
    package: number | null;
    system: number | null;
  };
  cpu: {
    usage: number;
    user: number;
    sys: number;
    idle: number;
    cores: number[];
    clusters: ClusterReading[];
  };
  gpu: { usage: number | null; freqMHz: number | null; maxFreqMHz: number | null };
  memory: {
    total: number;
    used: number;
    appMemory: number;
    wired: number;
    compressed: number;
    cached: number;
    swapUsed: number;
    swapTotal: number;
    pressure: number;
  };
  battery: {
    percent: number | null;
    charging: boolean;
    externalPower: boolean;
    temperature: number | null;
    cycleCount: number | null;
    healthPercent: number | null;
    watts: number | null;
    designCapacity: number | null;
    maxCapacity: number | null;
  } | null;
  network: { readBytes: number; writeBytes: number };
  disk: { readBytes: number; writeBytes: number };
  throttle: ThrottleReading;
  uptimeSeconds: number;
  loadAverage: number[];
}

export interface StaticInfo {
  modelIdentifier: string;
  chip: string;
  cpuCores: number;
  performanceCores: number;
  efficiencyCores: number;
  gpuCores: number | null;
  memoryBytes: number;
  osVersion: string;
  hostName: string;
  hasFans: boolean;
  sensorCount: number;
  capabilities: string[];
}

export interface HistoryPoint {
  t: number;
  cpuTemp: number | null;
  gpuTemp: number | null;
  maxTemp: number | null;
  cpuUsage: number;
  gpuUsage: number | null;
  cpuPower: number | null;
  gpuPower: number | null;
  packagePower: number | null;
  systemPower: number | null;
  memoryUsed: number;
  fanRpm: number | null;
  throttled: boolean;
}

export interface StreamStatus {
  running: boolean;
  error: string | null;
}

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

/** At `temp` °C, run at `percent` of each fan's min–max range. */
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
  onboardingComplete: boolean;
}

export interface Bootstrap {
  info: StaticInfo | null;
  settings: AppSettings;
  sample: Sample | null;
  history: HistoryPoint[];
  status: StreamStatus;
}

const HISTORY_LIMIT = 300;

export const DEFAULT_SETTINGS: AppSettings = {
  intervalMs: 1000,
  temperatureUnit: "C",
  appearance: "light",
  menuBarMetric: "cpuTemp",
  showMenuBarIcon: true,
  fanMode: "auto",
  fanManualPercent: 50,
  fanCurve: [
    { temp: 40, percent: 0 },
    { temp: 55, percent: 20 },
    { temp: 70, percent: 45 },
    { temp: 80, percent: 70 },
    { temp: 90, percent: 100 },
  ],
  onboardingComplete: false,
};

function ipc() {
  return window.glazeAPI.glaze.ipc;
}

/** `ipcMain.broadcast` may deliver either the value or a single-element argument list. */
function unwrap<T>(params: unknown): T {
  return (Array.isArray(params) ? params[0] : params) as T;
}

export function isThrottled(sample: Sample): boolean {
  const level = sample.throttle.pressureLevel;
  return level !== "nominal" && level !== "unknown";
}

function toHistoryPoint(sample: Sample): HistoryPoint {
  return {
    t: sample.timestamp,
    cpuTemp: sample.temps.cpu ?? null,
    gpuTemp: sample.temps.gpu ?? null,
    maxTemp: sample.temps.max ?? null,
    cpuUsage: sample.cpu.usage,
    gpuUsage: sample.gpu.usage,
    cpuPower: sample.power.cpu,
    gpuPower: sample.power.gpu,
    packagePower: sample.power.package,
    systemPower: sample.power.system,
    memoryUsed: sample.memory.used,
    fanRpm: sample.fans.length > 0 ? Math.max(...sample.fans.map((fan) => fan.rpm)) : null,
    throttled: isThrottled(sample),
  };
}

export function updateSettings(patch: Partial<AppSettings>): void {
  void ipc().invoke("settings:update", patch);
}

// ── Fan control ───────────────────────────────────────────────────────

export type FanHelperStatus =
  | "unsupported"
  | "notInstalled"
  | "installing"
  | "starting"
  | "ready"
  | "outdated"
  | "error";

export interface FanControlState {
  helper: FanHelperStatus;
  error: string | null;
  controlTemp: number | null;
  percent: number | null;
  targets: number[];
}

const DEFAULT_FAN_CONTROL: FanControlState = {
  helper: "notInstalled",
  error: null,
  controlTemp: null,
  percent: null,
  targets: [],
};

export const FAN_CURVE_RANGE = { min: 30, max: 100 };
export const FAN_CURVE_MIN_GAP = 2;
/** Above this the backend ignores the curve and runs the fans flat out. */
export const FAN_SAFETY_TEMP = 95;

export const FAN_CURVE_PRESETS: Array<{ name: string; curve: FanCurvePoint[] }> = [
  {
    name: "Quiet",
    curve: [
      { temp: 45, percent: 0 },
      { temp: 62, percent: 10 },
      { temp: 75, percent: 35 },
      { temp: 85, percent: 65 },
      { temp: 94, percent: 100 },
    ],
  },
  { name: "Balanced", curve: DEFAULT_SETTINGS.fanCurve },
  {
    name: "Cool",
    curve: [
      { temp: 35, percent: 10 },
      { temp: 50, percent: 35 },
      { temp: 60, percent: 60 },
      { temp: 70, percent: 85 },
      { temp: 80, percent: 100 },
    ],
  },
];

export function sameCurve(a: FanCurvePoint[], b: FanCurvePoint[]): boolean {
  return (
    a.length === b.length &&
    a.every((point, index) => point.temp === b[index].temp && point.percent === b[index].percent)
  );
}

/** Linear interpolation along the curve, flat beyond its ends (mirrors the backend). */
export function curvePercent(curve: FanCurvePoint[], temp: number): number {
  if (curve.length === 0) return 100;
  if (temp <= curve[0].temp) return curve[0].percent;
  for (let index = 1; index < curve.length; index += 1) {
    const previous = curve[index - 1];
    const next = curve[index];
    if (temp <= next.temp) {
      const share = (temp - previous.temp) / (next.temp - previous.temp || 1);
      return previous.percent + share * (next.percent - previous.percent);
    }
  }
  return curve[curve.length - 1].percent;
}

/** The curve follows whichever of the CPU and GPU is hotter. */
export function controlTemperature(sample: Sample | null): number | null {
  if (!sample) return null;
  const candidates = [sample.temps.cpuMax, sample.temps.cpu, sample.temps.gpu].filter(
    (value): value is number => typeof value === "number" && Number.isFinite(value),
  );
  return candidates.length > 0 ? Math.max(...candidates) : null;
}

export function fanTargetRpm(fan: FanReading, percent: number): number {
  return Math.round(fan.minRpm + ((fan.maxRpm - fan.minRpm) * percent) / 100);
}

export function useFanControl(): FanControlState {
  const query = useQuery({
    queryKey: ["fans", "state"],
    queryFn: () => ipc().invoke<FanControlState>("fans:getState"),
    staleTime: Infinity,
    refetchOnWindowFocus: false,
  });
  const [live, setLive] = useState<FanControlState | null>(null);

  useEffect(
    () =>
      ipc().onNotification("fans:state", (params) => {
        setLive(unwrap<FanControlState>(params));
      }),
    [],
  );

  return live ?? query.data ?? DEFAULT_FAN_CONTROL;
}

export function installFanHelper(): void {
  void ipc().invoke("fans:installHelper");
}

export function uninstallFanHelper(): void {
  void ipc().invoke("fans:uninstallHelper");
}

export interface MetricsState {
  info: StaticInfo | null;
  settings: AppSettings;
  sample: Sample | null;
  history: HistoryPoint[];
  status: StreamStatus;
  isLoading: boolean;
}

export function useMetrics(): MetricsState {
  const bootstrap = useQuery({
    queryKey: ["sensors", "bootstrap"],
    queryFn: () => ipc().invoke<Bootstrap>("sensors:bootstrap"),
    staleTime: Infinity,
    refetchOnWindowFocus: false,
  });

  const [sample, setSample] = useState<Sample | null>(null);
  const [history, setHistory] = useState<HistoryPoint[]>([]);
  const [settings, setSettings] = useState<AppSettings | null>(null);
  const [status, setStatus] = useState<StreamStatus | null>(null);

  useEffect(() => {
    const data = bootstrap.data;
    if (!data) return;
    setSample((current) => current ?? data.sample);
    setHistory((current) => (current.length > 0 ? current : data.history));
    setSettings((current) => current ?? data.settings);
    setStatus((current) => current ?? data.status);
  }, [bootstrap.data]);

  useEffect(() => {
    const offSample = ipc().onNotification("sensors:sample", (params) => {
      const next = unwrap<Sample>(params);
      setSample(next);
      setHistory((current) => [...current, toHistoryPoint(next)].slice(-HISTORY_LIMIT));
      setStatus({ running: true, error: null });
    });

    const offSettings = ipc().onNotification("settings:changed", (params) => {
      setSettings(unwrap<AppSettings>(params));
    });

    const offStatus = ipc().onNotification("sensors:status", (params) => {
      setStatus(unwrap<StreamStatus>(params));
    });

    return () => {
      offSample();
      offSettings();
      offStatus();
    };
  }, []);

  return {
    info: bootstrap.data?.info ?? null,
    settings: settings ?? bootstrap.data?.settings ?? DEFAULT_SETTINGS,
    sample,
    history,
    status: status ?? { running: false, error: null },
    isLoading: bootstrap.isLoading,
  };
}

// ── Formatting ────────────────────────────────────────────────────────

export function toDisplayTemperature(celsius: number, unit: TemperatureUnit): number {
  return unit === "F" ? celsius * 1.8 + 32 : celsius;
}

export function formatTemperature(
  celsius: number | null | undefined,
  unit: TemperatureUnit,
  digits = 0,
): string {
  if (celsius === null || celsius === undefined) return "--";
  return `${toDisplayTemperature(celsius, unit).toFixed(digits)}°`;
}

export function formatWatts(watts: number | null | undefined, digits = 2): string {
  if (watts === null || watts === undefined) return "--";
  return watts.toFixed(digits);
}

export function formatPercent(value: number | null | undefined, digits = 0): string {
  if (value === null || value === undefined) return "--";
  return value.toFixed(digits);
}

export function formatBytes(bytes: number): string {
  if (!Number.isFinite(bytes) || bytes <= 0) return "0 B";
  const units = ["B", "KB", "MB", "GB", "TB"];
  const exponent = Math.min(Math.floor(Math.log(bytes) / Math.log(1024)), units.length - 1);
  const value = bytes / Math.pow(1024, exponent);
  return `${value.toFixed(value >= 100 || exponent === 0 ? 0 : 1)} ${units[exponent]}`;
}

export function formatRate(bytesPerSecond: number): string {
  return `${formatBytes(bytesPerSecond)}/s`;
}

export function formatFrequency(mhz: number | null | undefined): string {
  if (mhz === null || mhz === undefined) return "--";
  return mhz >= 1000 ? `${(mhz / 1000).toFixed(2)} GHz` : `${Math.round(mhz)} MHz`;
}

export function formatRpm(rpm: number): string {
  return `${Math.round(rpm).toLocaleString()} rpm`;
}

export function formatUptime(seconds: number): string {
  const days = Math.floor(seconds / 86400);
  const hours = Math.floor((seconds % 86400) / 3600);
  const minutes = Math.floor((seconds % 3600) / 60);
  if (days > 0) return `${days}d ${hours}h ${minutes}m`;
  if (hours > 0) return `${hours}h ${minutes}m`;
  return `${minutes}m`;
}

const SENSOR_GROUP_LABELS: Record<string, string> = {
  pcpu: "P-cores",
  ecpu: "E-cores",
  cpuDie: "CPU die",
  gpu: "GPU",
  soc: "SoC",
  ane: "Neural",
  ssd: "Storage",
  battery: "Battery",
  wifi: "Wi-Fi",
  display: "Display",
  pmu: "PMU",
  cal: "Calibration",
  other: "Other",
};

export function sensorGroupLabel(group: string): string {
  return SENSOR_GROUP_LABELS[group] ?? group;
}

export interface AggregatedSensor {
  name: string;
  group: string;
  value: number;
  count: number;
}

/** Several probes share a name; show one averaged row per name. */
export function aggregateSensors(sensors: SensorReading[]): AggregatedSensor[] {
  const byName = new Map<string, { group: string; total: number; count: number }>();

  for (const sensor of sensors) {
    const entry = byName.get(sensor.name);
    if (entry) {
      entry.total += sensor.value;
      entry.count += 1;
    } else {
      byName.set(sensor.name, { group: sensor.group, total: sensor.value, count: 1 });
    }
  }

  return [...byName.entries()]
    .map(([name, entry]) => ({
      name,
      group: entry.group,
      value: entry.total / entry.count,
      count: entry.count,
    }))
    .sort((a, b) => b.value - a.value);
}

// ── Colour roles ──────────────────────────────────────────────────────

export type Tone = "blue" | "purple" | "magenta" | "green" | "yellow" | "orange" | "red";

/** System support colour for bars, sparklines and other custom graphics. */
export function toneColor(tone: Tone): string {
  return `var(--${tone})`;
}

export function loadTone(percent: number | null | undefined): Tone {
  if (percent === null || percent === undefined) return "blue";
  if (percent >= 90) return "red";
  if (percent >= 70) return "orange";
  return "blue";
}

export function temperatureTextColor(celsius: number): "primary" | "orange" | "red" {
  if (celsius >= 95) return "red";
  if (celsius >= 80) return "orange";
  return "primary";
}

// ── Dials ─────────────────────────────────────────────────────────────

/** Dial span for temperatures, in °C. */
export const TEMPERATURE_SCALE = { min: 20, max: 105 };

/** Numeral colour along the dial's blue → purple → red gradient. */
export function dialColor(fraction: number): string {
  const f = Math.min(1, Math.max(0, fraction));
  if (f <= 0.5) {
    const share = Math.round((f / 0.5) * 100);
    return `color-mix(in oklab, var(--dial-mid) ${share}%, var(--dial-cool))`;
  }
  const share = Math.round(((f - 0.5) / 0.5) * 100);
  return `color-mix(in oklab, var(--dial-hot) ${share}%, var(--dial-mid))`;
}

/** Rounds a dial maximum up to a readable scale value. */
export function niceCeiling(value: number): number {
  const steps = [10, 15, 20, 30, 40, 60, 80, 100, 120, 160, 200, 300];
  return steps.find((step) => step >= value) ?? Math.ceil(value / 100) * 100;
}

export function valueRange(values: Array<number | null>): { low: number; high: number } | null {
  let low = Infinity;
  let high = -Infinity;
  for (const value of values) {
    if (value === null || !Number.isFinite(value)) continue;
    if (value < low) low = value;
    if (value > high) high = value;
  }
  return low === Infinity ? null : { low, high };
}

/** Span of the in-memory history, in whole minutes. */
export function historyMinutes(history: HistoryPoint[]): number {
  if (history.length < 2) return 0;
  return Math.max(1, Math.round((history[history.length - 1].t - history[0].t) / 60_000));
}

// ── Throttling ────────────────────────────────────────────────────────

export type BadgeTone = "secondary" | "green" | "yellow" | "orange" | "red";

interface PressureInfo {
  label: string;
  color: BadgeTone;
  summary: string;
}

const PRESSURE_INFO: Record<PressureLevel, PressureInfo> = {
  nominal: {
    label: "Nominal",
    color: "green",
    summary: "Running at full performance. macOS isn't limiting the chip for heat.",
  },
  moderate: {
    label: "Moderate",
    color: "yellow",
    summary: "macOS has started trimming performance to keep temperatures in check.",
  },
  heavy: {
    label: "Heavy",
    color: "orange",
    summary: "Performance is being reduced noticeably so the chip can cool down.",
  },
  trapping: {
    label: "Trapping",
    color: "red",
    summary: "Severe thermal limiting is in effect.",
  },
  sleeping: {
    label: "Sleeping",
    color: "red",
    summary: "The system is at its thermal limit and may sleep to protect itself.",
  },
  unknown: {
    label: "Unknown",
    color: "secondary",
    summary: "The thermal pressure level isn't available right now.",
  },
};

export function pressureInfo(level: string | undefined): PressureInfo {
  return PRESSURE_INFO[(level ?? "unknown") as PressureLevel] ?? PRESSURE_INFO.unknown;
}

const THERMAL_STATE_LABELS: Record<string, string> = {
  nominal: "Nominal",
  fair: "Fair",
  serious: "Serious",
  critical: "Critical",
};

export function thermalStateLabel(state: string | undefined): string {
  if (!state) return "--";
  return THERMAL_STATE_LABELS[state] ?? "Unknown";
}

export function clusterLabel(cluster: ClusterReading): string {
  if (cluster.name === "ecpu") return "E-cores";
  if (cluster.name === "pcpu") return "P-cores";
  return cluster.label;
}

export interface ClockHeadroom {
  label: string;
  freqMHz: number | null;
  maxFreqMHz: number | null;
  ratio: number | null;
  limited: boolean;
}

/**
 * Current clock against the top of the DVFS table.
 *
 * Low clocks at light load are ordinary power saving, so a cluster only counts as
 * limited when it is busy yet well below peak. E-cores are never flagged: macOS
 * deliberately parks them at lower frequencies.
 */
export function clockHeadroom(
  label: string,
  freqMHz: number | null,
  maxFreqMHz: number | null,
  activeRatio: number,
  canBeLimited: boolean,
): ClockHeadroom {
  const ratio =
    freqMHz !== null && maxFreqMHz !== null && maxFreqMHz > 0
      ? Math.min(1, freqMHz / maxFreqMHz)
      : null;
  return {
    label,
    freqMHz,
    maxFreqMHz,
    ratio,
    limited: canBeLimited && activeRatio >= 0.7 && ratio !== null && ratio < 0.75,
  };
}
