/**
 * Fan control through the privileged helper.
 *
 * Writing fan speeds needs root, so the `sensors` binary is installed once (with
 * an administrator prompt) as a LaunchDaemon running `--fan-daemon`. This
 * service talks to it over a Unix socket: on every sensor sample it computes a
 * target for each fan from the Manual percentage or the temperature curve and
 * sends it. The helper hands the fans back to macOS whenever this connection
 * closes or goes quiet, so quitting or crashing never leaves the fans pinned.
 */

import { execFile } from "child_process";
import * as fs from "fs";
import * as net from "net";
import * as os from "os";
import * as path from "path";
import { promisify } from "util";

import { app, ipcMain, logger } from "@glaze/core/backend";

import sensorsBinaryPath from "swift:../../native/sensors";

import { getLatestSample, loadStaticInfo, onSample, type Sample } from "./sensor-service.js";
import {
  getSettings,
  updateSettings,
  type AppSettings,
  type FanCurvePoint,
} from "./settings-service.js";

const execFileAsync = promisify(execFile);

// Must match FanDaemon.swift.
const HELPER_LABEL = "app.checkurthermals.fanhelper";
const HELPER_VERSION = 1;
const HELPER_BINARY = `/Library/PrivilegedHelperTools/${HELPER_LABEL}`;
const HELPER_PLIST = `/Library/LaunchDaemons/${HELPER_LABEL}.plist`;
const HELPER_SOCKET = `/var/run/${HELPER_LABEL}.sock`;

const REQUEST_TIMEOUT_MS = 6_000;
const RETRY_INTERVAL_MS = 10_000;
/** At or above this temperature the curve is ignored and fans run flat out. */
const SAFETY_TEMP = 95;
/** Exponential smoothing so the fans don't chase every one-second spike. */
const TEMP_SMOOTHING = 0.35;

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
  /** Smoothed temperature the curve follows, in °C. */
  controlTemp: number | null;
  /** Percent of each fan's range being requested; null while macOS is in control. */
  percent: number | null;
  /** Requested rpm per fan, in sample order. */
  targets: number[];
}

interface HelperReply {
  ok: boolean;
  version?: number;
  fans?: number;
  applied?: number[];
  error?: string;
}

let state: FanControlState = {
  helper: "notInstalled",
  error: null,
  controlTemp: null,
  percent: null,
  targets: [],
};

let socket: net.Socket | null = null;
let buffer = "";
const waiters: Array<{
  resolve: (reply: HelperReply) => void;
  reject: (error: Error) => void;
  timer: NodeJS.Timeout;
}> = [];

let controlling = false;
let busy = false;
let smoothedTemp: number | null = null;
let lastRetryAt = 0;

export function getFanControlState(): FanControlState {
  return state;
}

function setState(patch: Partial<FanControlState>): void {
  state = { ...state, ...patch };
  ipcMain.broadcast("fans:state", state);
}

function errorMessage(error: unknown): string {
  return error instanceof Error ? error.message : String(error);
}

// ── Socket client ─────────────────────────────────────────────────────

function failWaiters(error: Error): void {
  for (const waiter of waiters.splice(0)) {
    clearTimeout(waiter.timer);
    waiter.reject(error);
  }
}

function connect(): Promise<net.Socket> {
  if (socket && !socket.destroyed) return Promise.resolve(socket);

  return new Promise((resolve, reject) => {
    const next = net.createConnection(HELPER_SOCKET);
    next.setEncoding("utf-8");

    next.once("connect", () => {
      socket = next;
      resolve(next);
    });

    next.on("data", (chunk: string) => {
      buffer += chunk;
      let newline = buffer.indexOf("\n");
      while (newline >= 0) {
        const line = buffer.slice(0, newline);
        buffer = buffer.slice(newline + 1);
        const waiter = waiters.shift();
        if (waiter) {
          clearTimeout(waiter.timer);
          try {
            waiter.resolve(JSON.parse(line) as HelperReply);
          } catch {
            waiter.reject(new Error("The fan helper sent an unreadable reply"));
          }
        }
        newline = buffer.indexOf("\n");
      }
    });

    next.on("error", (error) => {
      reject(error);
      failWaiters(error);
    });

    next.on("close", () => {
      if (socket === next) socket = null;
      buffer = "";
      controlling = false;
      failWaiters(new Error("The fan helper disconnected"));
    });
  });
}

async function request(command: Record<string, unknown>): Promise<HelperReply> {
  const connection = await connect();
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => {
      reject(new Error("The fan helper did not respond"));
      connection.destroy();
    }, REQUEST_TIMEOUT_MS);
    waiters.push({ resolve, reject, timer });
    connection.write(`${JSON.stringify(command)}\n`);
  });
}

/** Closing the connection is itself the signal for the helper to restore automatic control. */
function disconnect(): void {
  socket?.end();
  socket = null;
  controlling = false;
}

// ── Helper status, install, removal ───────────────────────────────────

async function pingHelper(): Promise<HelperReply> {
  const reply = await request({ cmd: "ping" });
  if (!reply.ok) throw new Error(reply.error ?? "The fan helper refused the connection");
  return reply;
}

async function refreshHelperStatus(): Promise<void> {
  if (!fs.existsSync(HELPER_PLIST)) {
    disconnect();
    setState({ helper: "notInstalled", error: null });
    return;
  }

  try {
    const reply = await pingHelper();
    setState(
      reply.version === HELPER_VERSION
        ? { helper: "ready", error: null }
        : {
            helper: "outdated",
            error: "The fan helper is from an older version of the app. Update it to continue.",
          },
    );
  } catch (error) {
    logger.warn("fans", "Fan helper is installed but not responding", error);
    setState({
      helper: "error",
      error: "The fan helper is installed but not responding. Reinstall it from Settings.",
    });
  } finally {
    if (getSettings().fanMode === "auto") disconnect();
  }
}

async function waitForHelper(): Promise<void> {
  for (let attempt = 0; attempt < 20; attempt += 1) {
    try {
      const reply = await pingHelper();
      if (reply.version === HELPER_VERSION) return;
    } catch {
      // launchd is still starting it.
    }
    await new Promise((resolve) => setTimeout(resolve, 500));
  }
  throw new Error("The fan helper was installed but did not start");
}

function shellQuote(value: string): string {
  return `'${value.replace(/'/g, `'\\''`)}'`;
}

function xmlEscape(value: string): string {
  return value.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
}

function launchdPlist(uid: number): string {
  return `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>${HELPER_LABEL}</string>
  <key>ProgramArguments</key>
  <array>
    <string>${xmlEscape(HELPER_BINARY)}</string>
    <string>--fan-daemon</string>
    <string>--allowed-uid</string>
    <string>${uid}</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <true/>
  <key>StandardErrorPath</key>
  <string>/Library/Logs/${HELPER_LABEL}.log</string>
</dict>
</plist>
`;
}

function installScript(plistSource: string): string {
  const staged = `${HELPER_BINARY}.new`;
  return [
    "set -e",
    `launchctl bootout system/${HELPER_LABEL} 2>/dev/null && sleep 1 || true`,
    "mkdir -p /Library/PrivilegedHelperTools",
    `cp ${shellQuote(sensorsBinaryPath)} ${shellQuote(staged)}`,
    `chown root:wheel ${shellQuote(staged)}`,
    `chmod 755 ${shellQuote(staged)}`,
    `xattr -c ${shellQuote(staged)} 2>/dev/null || true`,
    `mv -f ${shellQuote(staged)} ${shellQuote(HELPER_BINARY)}`,
    `cp ${shellQuote(plistSource)} ${shellQuote(HELPER_PLIST)}`,
    `chown root:wheel ${shellQuote(HELPER_PLIST)}`,
    `chmod 644 ${shellQuote(HELPER_PLIST)}`,
    `launchctl bootstrap system ${shellQuote(HELPER_PLIST)} || { sleep 1; launchctl bootstrap system ${shellQuote(HELPER_PLIST)}; }`,
    "",
  ].join("\n");
}

function uninstallScript(): string {
  return [
    `launchctl bootout system/${HELPER_LABEL} 2>/dev/null || true`,
    `rm -f ${shellQuote(HELPER_PLIST)} ${shellQuote(HELPER_BINARY)} ${shellQuote(HELPER_SOCKET)}`,
    "",
  ].join("\n");
}

class UserCancelledError extends Error {}

/** Runs a root shell script behind the standard macOS administrator prompt. */
async function runAsAdministrator(script: string, prompt: string): Promise<void> {
  const directory = await fs.promises.mkdtemp(path.join(os.tmpdir(), "fan-helper-"));
  const scriptPath = path.join(directory, "run.sh");

  try {
    await fs.promises.writeFile(scriptPath, script, { mode: 0o700 });
    await execFileAsync(
      "/usr/bin/osascript",
      [
        "-e",
        "on run argv",
        "-e",
        'do shell script "/bin/sh " & quoted form of (item 1 of argv) with prompt (item 2 of argv) with administrator privileges',
        "-e",
        "end run",
        scriptPath,
        prompt,
      ],
      { timeout: 5 * 60_000 },
    );
  } catch (error) {
    const stderr =
      typeof error === "object" && error !== null && "stderr" in error
        ? String((error as { stderr: unknown }).stderr)
        : "";
    if (stderr.includes("-128")) throw new UserCancelledError("Cancelled");
    throw new Error(stderr.trim() || errorMessage(error));
  } finally {
    await fs.promises.rm(directory, { recursive: true, force: true });
  }
}

function appName(): string {
  return app.getName() || "This app";
}

async function stageAndInstall(): Promise<void> {
  const uid = process.getuid?.();
  if (uid === undefined) throw new Error("Could not determine the current user");

  const directory = await fs.promises.mkdtemp(path.join(os.tmpdir(), "fan-helper-plist-"));
  try {
    const plistPath = path.join(directory, `${HELPER_LABEL}.plist`);
    await fs.promises.writeFile(plistPath, launchdPlist(uid), { mode: 0o644 });
    await runAsAdministrator(
      installScript(plistPath),
      `${appName()} wants to install a helper that lets it control your Mac's fans. You only need to do this once.`,
    );
  } finally {
    await fs.promises.rm(directory, { recursive: true, force: true });
  }
}

export async function installFanHelper(): Promise<FanControlState> {
  if (state.helper === "installing") return state;
  const previous = state.helper;
  setState({ helper: "installing", error: null });

  try {
    disconnect();
    await stageAndInstall();
    setState({ helper: "starting" });
    await waitForHelper();
    logger.info("fans", "Fan helper installed");
    setState({ helper: "ready", error: null });
    applyFanSettings();
  } catch (error) {
    if (error instanceof UserCancelledError) {
      setState({ helper: previous, error: null });
    } else {
      logger.error("fans", "Fan helper install failed", error);
      setState({
        helper: "error",
        error: `Couldn't install the fan helper: ${errorMessage(error)}`,
      });
    }
  } finally {
    if (getSettings().fanMode === "auto") disconnect();
  }

  return state;
}

export async function uninstallFanHelper(): Promise<FanControlState> {
  try {
    disconnect();
    await runAsAdministrator(
      uninstallScript(),
      `${appName()} wants to remove its fan control helper. Your fans will return to automatic control.`,
    );
    if (getSettings().fanMode !== "auto") updateSettings({ fanMode: "auto" });
    logger.info("fans", "Fan helper removed");
    setState({ helper: "notInstalled", error: null, percent: null, targets: [] });
  } catch (error) {
    if (!(error instanceof UserCancelledError)) {
      logger.error("fans", "Fan helper removal failed", error);
      setState({ error: `Couldn't remove the fan helper: ${errorMessage(error)}` });
    }
    await refreshHelperStatus();
  }
  return state;
}

// ── Control loop ──────────────────────────────────────────────────────

/** Linear interpolation along the curve, flat beyond its ends. */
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
function controlTemperature(sample: Sample): number | null {
  const candidates = [sample.temps.cpuMax, sample.temps.cpu, sample.temps.gpu].filter(
    (value): value is number => typeof value === "number" && Number.isFinite(value),
  );
  return candidates.length > 0 ? Math.max(...candidates) : null;
}

function requestedPercent(settings: AppSettings, temp: number | null): number | null {
  if (temp !== null && temp >= SAFETY_TEMP) return 100;
  if (settings.fanMode === "manual") return settings.fanManualPercent;
  if (settings.fanMode === "curve" && temp !== null) return curvePercent(settings.fanCurve, temp);
  return null;
}

async function releaseToMacOS(): Promise<void> {
  if (controlling) {
    try {
      await request({ cmd: "auto" });
    } catch (error) {
      logger.warn("fans", "Could not ask the helper to restore automatic control", error);
    }
  }
  disconnect();
  if (state.percent !== null || state.targets.length > 0) setState({ percent: null, targets: [] });
}

async function tick(sample: Sample | null): Promise<void> {
  if (!sample || sample.fans.length === 0 || busy) return;
  const settings = getSettings();

  const raw = controlTemperature(sample);
  smoothedTemp =
    raw === null
      ? null
      : smoothedTemp === null || raw >= SAFETY_TEMP
        ? raw
        : smoothedTemp + TEMP_SMOOTHING * (raw - smoothedTemp);
  if (state.controlTemp !== smoothedTemp) state = { ...state, controlTemp: smoothedTemp };

  if (settings.fanMode === "auto") {
    if (controlling || socket) await releaseToMacOS();
    return;
  }

  if (state.helper !== "ready") {
    const retryable = state.helper === "error" || state.helper === "starting";
    if (retryable && Date.now() - lastRetryAt > RETRY_INTERVAL_MS) {
      lastRetryAt = Date.now();
      await refreshHelperStatus();
    }
    return;
  }

  const percent = requestedPercent(settings, smoothedTemp);
  if (percent === null) {
    // No temperature to follow: safer to let macOS decide.
    await releaseToMacOS();
    return;
  }

  const targets = sample.fans.map((fan) =>
    Math.round(fan.minRpm + ((fan.maxRpm - fan.minRpm) * percent) / 100),
  );

  busy = true;
  try {
    const reply = await request({
      cmd: "set",
      fans: targets.map((rpm, index) => ({ index, rpm })),
    });
    if (!reply.ok) throw new Error(reply.error ?? "The fan helper refused the change");
    controlling = true;
    setState({ error: null, percent, targets: reply.applied ?? targets });
  } catch (error) {
    logger.warn("fans", "Fan update failed", error);
    disconnect();
    setState({ error: errorMessage(error), percent: null, targets: [] });
    if (!fs.existsSync(HELPER_PLIST)) setState({ helper: "notInstalled" });
  } finally {
    busy = false;
  }
}

/** Re-evaluates immediately after a fan setting changes instead of waiting for the next sample. */
export function applyFanSettings(): void {
  void tick(getLatestSample());
}

export async function initFanControl(): Promise<void> {
  const info = await loadStaticInfo();
  if (info && !info.hasFans) {
    setState({ helper: "unsupported" });
    return;
  }

  await refreshHelperStatus();
  onSample((sample) => void tick(sample));
}

/** On quit: ask for automatic control, then close (which triggers it regardless). */
export function shutdownFanControl(): void {
  if (!socket) return;
  try {
    socket.write(`${JSON.stringify({ cmd: "auto" })}\n`);
  } finally {
    socket.end();
    socket = null;
  }
}
