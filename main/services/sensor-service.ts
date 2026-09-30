/**
 * Supervises the native `sensors` sidecar.
 *
 * The sidecar streams one compact JSON sample per line. This service keeps the
 * newest sample plus a bounded history ring, re-broadcasts each sample to every
 * window, and restarts the process if it ever dies.
 */

import { execFile, spawn, type ChildProcess } from "child_process";
import * as readline from "readline";
import { promisify } from "util";

import { ipcMain, logger } from "@glaze/core/backend";

import sensorsBinaryPath from "swift:../../native/sensors";

import { updateTrayReadout } from "../windows/menubar-panel.js";

const execFileAsync = promisify(execFile);

const HISTORY_LIMIT = 300;
const RESTART_DELAY_MS = 2_000;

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

export interface ThrottleReading {
  pressureLevel: string;
  thermalState: string;
  lowPowerMode: boolean;
}

export interface ClusterReading {
  name: string;
  label: string;
  activeRatio: number;
  freqMHz: number | null;
  maxFreqMHz: number | null;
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

let child: ChildProcess | null = null;
let stopping = false;
let restartTimer: NodeJS.Timeout | null = null;
let currentIntervalMs = 1_000;

let latest: Sample | null = null;
let staticInfo: StaticInfo | null = null;
let status: StreamStatus = { running: false, error: null };
const history: HistoryPoint[] = [];
const sampleListeners = new Set<(sample: Sample) => void>();

/** Subscribes to every new sample; returns an unsubscribe function. */
export function onSample(listener: (sample: Sample) => void): () => void {
  sampleListeners.add(listener);
  return () => sampleListeners.delete(listener);
}

export function getLatestSample(): Sample | null {
  return latest;
}

export function getHistory(): HistoryPoint[] {
  return history;
}

export function getStatus(): StreamStatus {
  return status;
}

export function getStaticInfo(): StaticInfo | null {
  return staticInfo;
}

/** One-shot hardware description; cached for the app's lifetime. */
export async function loadStaticInfo(): Promise<StaticInfo | null> {
  if (staticInfo) return staticInfo;

  try {
    const { stdout } = await execFileAsync(sensorsBinaryPath, ["--info"], {
      timeout: 15_000,
      maxBuffer: 1024 * 1024,
    });
    staticInfo = JSON.parse(stdout.trim()) as StaticInfo;
    logger.info("sensors", "Sidecar capabilities", { capabilities: staticInfo.capabilities });
  } catch (error) {
    logger.error("sensors", "Failed to read static hardware info from sidecar", error);
  }

  return staticInfo;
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

/** Any pressure level above nominal means macOS is holding performance back for heat. */
function isThrottled(sample: Sample): boolean {
  const level = sample.throttle.pressureLevel;
  return level !== "nominal" && level !== "unknown";
}

function setStatus(next: StreamStatus): void {
  status = next;
  ipcMain.broadcast("sensors:status", next);
}

function scheduleRestart(): void {
  if (stopping || restartTimer) return;
  restartTimer = setTimeout(() => {
    restartTimer = null;
    startSensorStream(currentIntervalMs);
  }, RESTART_DELAY_MS);
}

export function startSensorStream(intervalMs: number): void {
  stopSensorStream();
  stopping = false;
  currentIntervalMs = intervalMs;

  logger.info("sensors", "Starting sensor sidecar", { intervalMs, binary: sensorsBinaryPath });

  try {
    child = spawn(sensorsBinaryPath, ["--interval", String(intervalMs)], {
      stdio: ["ignore", "pipe", "pipe"],
    });
  } catch (error) {
    setStatus({ running: false, error: `Could not start sensor helper: ${String(error)}` });
    scheduleRestart();
    return;
  }

  child.on("error", (error) => {
    logger.error("sensors", "Sensor sidecar failed to run", error);
    setStatus({ running: false, error: String(error) });
    child = null;
    scheduleRestart();
  });

  child.stderr?.on("data", (chunk: Buffer) => {
    const message = chunk.toString().trim();
    if (message) logger.warn("sensors", `sidecar: ${message}`);
  });

  child.on("exit", (code, signal) => {
    child = null;
    if (stopping) return;
    logger.warn("sensors", "Sensor sidecar exited unexpectedly", { code, signal });
    setStatus({ running: false, error: `Sensor helper exited (${code ?? signal ?? "unknown"})` });
    scheduleRestart();
  });

  if (!child.stdout) {
    setStatus({ running: false, error: "Sensor helper produced no output stream" });
    return;
  }

  readline.createInterface({ input: child.stdout }).on("line", (line) => {
    if (!line.startsWith("{")) return;

    let sample: Sample;
    try {
      sample = JSON.parse(line) as Sample;
    } catch (error) {
      logger.warn("sensors", "Discarded malformed sample", error);
      return;
    }

    latest = sample;
    history.push(toHistoryPoint(sample));
    if (history.length > HISTORY_LIMIT) history.splice(0, history.length - HISTORY_LIMIT);

    if (!status.running) setStatus({ running: true, error: null });

    ipcMain.broadcast("sensors:sample", sample);
    updateTrayReadout(sample);
    for (const listener of sampleListeners) listener(sample);
  });
}

export function restartSensorStream(intervalMs: number): void {
  if (intervalMs === currentIntervalMs && child) return;
  startSensorStream(intervalMs);
}

export function stopSensorStream(): void {
  stopping = true;

  if (restartTimer) {
    clearTimeout(restartTimer);
    restartTimer = null;
  }

  if (child) {
    child.removeAllListeners();
    child.kill("SIGTERM");
    child = null;
  }

  status = { running: false, error: null };
}
