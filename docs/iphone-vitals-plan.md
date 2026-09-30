# iPhone Vitals — Build Plan

A handoff brief for building an iPhone companion to **CheckUrThermals** (a macOS thermal
monitor). Build it as a standalone Expo / React Native app. Everything needed is in this file.

---

## 1. Goal and hard constraints

Build an iPhone app that shows the device's live "vitals" — thermal state, Low Power Mode,
battery, CPU, memory, storage, network — in a calm, Apple-quality UI modelled on the Mac app's
thermostat dials.

**Non-negotiable constraints (iOS sandbox / App Review):**

- Use **public APIs only**. No IOKit, IOReport, SMC, HID sensor, `dlopen` of private frameworks,
  or private selectors. The app must pass App Review.
- iOS **does not expose temperatures in degrees**. The only thermal signal is
  `ProcessInfo.thermalState` (4 levels). Never show or imply °C/°F.
- iOS **does not expose** battery temperature, battery health, cycle count, per-component power,
  clock speeds, or fans. Do not try to obtain them.
- Apps are suspended in the background. Monitoring, history logging and polling happen **only
  while the app is in the foreground**. Do not use background modes (audio, location) as a
  workaround — that gets apps rejected.

---

## 2. Stack

| Concern | Choice |
|---|---|
| Framework | Latest stable **Expo SDK** with **expo-router**, TypeScript strict |
| Build | **Development build** (`npx expo prebuild`, `npx expo run:ios`) — not Expo Go (custom native code) |
| Native code | Local **Expo Module** in Swift: `npx create-expo-module@latest --local device-vitals` |
| Drawing | `react-native-svg` |
| Animation | `react-native-reanimated` (springs, `useReducedMotion`) |
| Storage | `expo-sqlite` for history; `@react-native-async-storage/async-storage` or `expo-sqlite/kv-store` for settings |
| Haptics | `expo-haptics` (optional, see §7) |
| Min iOS | 16.0 |

Requires Xcode (26.x available on the dev machine). A free Apple ID can install on a personal
device (expires after 7 days); App Store/TestFlight needs the paid Apple Developer Program.

---

## 3. Project structure

```
iphone-vitals/
  app/
    _layout.tsx          # theme provider, tab navigator (Dashboard, Timeline, Settings)
    index.tsx            # Dashboard
    timeline.tsx         # History
    settings.tsx         # Settings
  modules/device-vitals/
    ios/DeviceVitalsModule.swift
    ios/CPUSampler.swift
    ios/NetworkCounters.swift
    ios/DeviceModels.swift
    src/index.ts         # typed JS wrapper + event subscriptions
    expo-module.config.json
  src/
    components/  Dial.tsx  ThermalDial.tsx  Bar.tsx  MetricRow.tsx  Section.tsx
                 Sparkline.tsx  StateBadge.tsx  Swap.tsx  PressableScale.tsx
    lib/         useVitals.ts  history.ts  format.ts  theme.ts  motion.ts  settings.ts
  app.json
```

---

## 4. Native module contract (`device-vitals`)

Implement exactly this surface. All functions are synchronous unless noted; they must never throw
— return `null` for any value the OS refuses.

```ts
export type ThermalState = "nominal" | "fair" | "serious" | "critical";
export type BatteryState = "unknown" | "unplugged" | "charging" | "full";

export interface DeviceInfo {
  modelIdentifier: string;   // e.g. "iPhone17,1" (simulator: SIMULATOR_MODEL_IDENTIFIER env)
  marketingName: string;     // e.g. "iPhone 16 Pro"; falls back to modelIdentifier
  chip: string | null;       // e.g. "A18 Pro"; null if unknown
  cpuCores: number;          // ProcessInfo.processorCount
  activeCores: number;       // ProcessInfo.activeProcessorCount
  physicalMemoryBytes: number;
  osVersion: string;         // "iOS 26.0"
}

export interface VitalsSnapshot {
  timestamp: number;                 // ms since epoch
  thermalState: ThermalState;
  lowPowerMode: boolean;
  battery: { level: number | null; state: BatteryState }; // level 0–1; null when -1 (simulator)
  storage: { totalBytes: number; availableBytes: number } | null;
  memory: {
    physicalBytes: number;
    appAvailableBytes: number;       // os_proc_available_memory()
    system: { usedBytes: number; wiredBytes: number; compressedBytes: number; freeBytes: number } | null;
  };
  cpu: { usage: number; perCore: number[] } | null; // 0–100, delta since previous getSnapshot()
  network: { wifiRx: number; wifiTx: number; cellRx: number; cellTx: number } | null; // cumulative bytes
}

export function getDeviceInfo(): DeviceInfo;
export function getSnapshot(): VitalsSnapshot;

// Events (Expo module events) — fire immediately on change, independent of polling:
//   "onThermalStateChange" { thermalState }
//   "onPowerStateChange"   { lowPowerMode }
//   "onBatteryChange"      { level, state }
```

### Native implementation notes

- **Thermal state:** `ProcessInfo.processInfo.thermalState` and
  `ProcessInfo.thermalStateDidChangeNotification`. Map `.nominal/.fair/.serious/.critical`.
- **Low Power Mode:** `ProcessInfo.processInfo.isLowPowerModeEnabled` and
  `.NSProcessInfoPowerStateDidChange`.
- **Battery:** set `UIDevice.current.isBatteryMonitoringEnabled = true` in `OnCreate`; read
  `batteryLevel` (−1 → `null`) and `batteryState`; observe `batteryLevelDidChangeNotification` and
  `batteryStateDidChangeNotification`. Must run on the main thread.
- **Storage:** `URL(fileURLWithPath: NSHomeDirectory())` resource values
  `.volumeTotalCapacityKey` and `.volumeAvailableCapacityForImportantUsageKey`.
- **Memory:** `ProcessInfo.physicalMemory`; `os_proc_available_memory()`; system stats via
  `host_statistics64(mach_host_self(), HOST_VM_INFO64, …)` × `vm_kernel_page_size`
  (used = active + wired + compressed). Return `system: null` if the call fails.
- **CPU:** `host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, …)`. Keep the previous
  tick counts in the module; usage = busy ticks delta / total ticks delta per core. **Always
  `vm_deallocate` the returned array.** First call returns zeros. Return `null` on
  `KERN_FAILURE`.
- **Network:** `getifaddrs`; for `AF_LINK` entries read `ifa_data` as `if_data`
  (`ifi_ibytes`/`ifi_obytes`). `en0` = Wi‑Fi, `pdp_ip*` = cellular (sum them). Counters are
  32-bit and wrap at 4 GiB — the JS layer computes rates and must treat a negative delta as a
  wrap/reset (skip that sample). Return `null` on failure.
- **Device models:** `utsname().machine`; ship a lookup table (identifier → marketing name,
  chip) covering iPhone XS onward. Unknown identifiers fall back gracefully.

### Step-1 verification (do this before building UI)

On a **physical iPhone** on current iOS, log one `getSnapshot()` per second for 30 s and confirm
which of `cpu`, `memory.system`, and `network` return real, changing values. **Any that are
refused or constant: hide those rows in the UI** rather than showing fake data. Record the
result in the README.

### Privacy manifest

Disk-space APIs are "required reason" APIs. Add to `app.json`:

```json
"ios": {
  "privacyManifests": {
    "NSPrivacyAccessedAPITypes": [
      { "NSPrivacyAccessedAPIType": "NSPrivacyAccessedAPICategoryDiskSpace",
        "NSPrivacyAccessedAPITypeReasons": ["85F4.1"] }
    ]
  }
}
```

Do **not** display system uptime (`systemUptime` / boot time are required-reason APIs with no
reason that covers showing it to the user). Use `Date.now()` for all timestamps.

---

## 5. Data flow (JS)

- `useVitals()` hook: polls `getSnapshot()` every `intervalMs` (default 1000; options 1000/2000/5000)
  **only while `AppState` is `active`**; subscribes to the three native events for instant
  updates; derives network rates (bytes/s) from consecutive snapshots; keeps a 300-point
  in-memory ring for sparklines (CPU %, memory used, battery level).
- `history.ts` (expo-sqlite), three tables:
  - `sessions(start_ms, end_ms)` — one row per foreground session (open on `active`, close on
    `background`/`inactive`).
  - `thermal_events(ts_ms, state)` — insert on app start and on every thermal-state change.
  - `battery_samples(ts_ms, level, state, low_power)` — at most one row per minute.
  - Prune rows older than 7 days on launch.
- **Time-at-state** = for each thermal state, total duration inside foreground sessions,
  computed from `thermal_events` clipped to `sessions`. "Time elevated" = Fair + Serious + Critical.

---

## 6. UI specification

Tabs: **Dashboard**, **Timeline**, **Settings** (SF-style tab bar). Light appearance by default,
System/Light/Dark selectable. Layout uses iOS grouped style: page background + rounded cards.

### Theme tokens

| Token | Light | Dark |
|---|---|---|
| Page background | `#F2F2F7` | `#000000` |
| Card | `#FFFFFF` | `#1C1C1E` |
| Text primary | `#000000` | `#FFFFFF` |
| Text secondary | `rgba(60,60,67,0.6)` | `rgba(235,235,245,0.6)` |
| Track / fill-subtle | `rgba(120,120,128,0.16)` | `rgba(120,120,128,0.32)` |
| Blue (dial cool) | `#007AFF` | `#0A84FF` |
| Dial mid (violet) | `#9061C2` | `#A57AD6` |
| Dial hot (red) | `#F0443A` | `#FF5A4F` |
| Dial band (highlight) | `#FBE29A` | `rgba(251,226,154,0.28)` |
| Knob | `#FFFFFF` | `#ECECF1` |
| Green / Orange | `#34C759` / `#FF9500` | `#30D158` / `#FF9F0A` |

Card radius 16, card padding 16, gaps 12–16. Numerals use tabular figures
(`fontVariant: ['tabular-nums']`). Large numerals weight 300.

### Dial component (port of the Mac `Dial`)

SVG `viewBox 0 0 200 200`, centre (100,100). Angles in SVG space (0° = east, clockwise).

- `START_ANGLE = 135`, `SWEEP = 270` (opens at the bottom).
- Outer track: radius 84, stroke 8, round caps, colour = track token.
- Value arc: same radius/width, horizontal linear gradient (x 16→184) cool → mid (0.5) → hot.
- Knob: circle r 9 at the value angle, knob colour, soft drop shadow (dy 1.5, blur 2, 28%).
- Inner band: circle radius 64, stroke 14, colour = fill-subtle; 37 ticks from radius 60.5 to
  67.5 (every 6th tick thicker, 1.4 vs 0.9); a highlighted band segment in the band colour.
- Centre: large numeral (font 46, weight 300) coloured by position along the gradient, plus a
  small caption (font 10, weight 500, letter-spacing 0.08em, secondary colour).

### Dashboard

1. **Thermal hero card** — `ThermalDial`: the Dial divided into **4 equal segments** labelled
   Nominal / Fair / Serious / Critical. Knob sits at the segment centre (fractions 0.125, 0.375,
   0.625, 0.875); the band highlights the current segment. Centre text: state name (not a
   number); caption: "THERMAL STATE". Below: one sentence per state —
   - Nominal: "Running cool. No limits in place."
   - Fair: "Slightly warm. iOS may start trimming background work."
   - Serious: "Hot. iOS is reducing performance to cool down."
   - Critical: "Very hot. Performance is heavily limited."
2. **Power card** — battery level (large numeral + thin bar; green, red below 20%), charging
   state, Low Power Mode badge (orange when on).
3. **Processor card** (if available) — total CPU % bar + sparkline; per-core mini vertical meters.
4. **Memory card** — used/total bar (if system stats available), app-available memory.
5. **Storage card** — available of total, bar.
6. **Network card** (if available) — Wi‑Fi and cellular in/out rates.
7. Footer: device marketing name · chip · iOS version.

Bars: 6 pt tall, pill radius, track + fill. Colour by load: <60% blue, 60–85% orange, >85% red.

### Timeline

- Segmented control: Today / 7 Days.
- Horizontal thermal-state strip across the period, coloured per state (blue, violet, orange,
  red), gaps where the app wasn't open (hatched/very faint).
- "Time elevated" summary and a per-state breakdown (duration + share bars).
- Battery level line chart for the period, with Low Power Mode spans shaded.
- Empty state when there's no history: "History is recorded while the app is open."

### Settings

Appearance (System/Light/Dark), refresh interval, "Clear history" (destructive, with a
confirmation alert), and a short "About the data" note stating what iOS does and doesn't expose.

---

## 7. Motion (keep it subtle)

Follow these rules — they match the Mac app:

- **Live values glide, never jump.** Knob, arcs, bars and meters animate on a smooth spring:
  `withSpring(target, { duration: 600, dampingRatio: 1 })` for dials,
  `{ duration: 450, dampingRatio: 1 }` for bars. Springs retarget mid-flight (interruptible).
- **Dial sweep-in once on first mount** (from 0), then only spring between values.
- **Thermal state change:** knob springs to the new segment; the state name cross-fades with a
  slight scale (opacity 0 → 1, scale 0.96 → 1, 220 ms, easing `Easing.bezier(0.23, 1, 0.32, 1)`).
  Optional: a light haptic (`Haptics.impactAsync(Light)`) only when moving **up** to Serious or
  Critical — never on every change.
- **Screen entrance:** cards fade up 6 pt, 320 ms, same bezier, staggered 40 ms — first mount of
  each screen only, not on every tab switch.
- **Press feedback:** pressable rows/buttons scale to 0.97 on press-in (100–160 ms).
- **Hot pulse:** when state is Serious/Critical, a soft pulsing halo behind the knob (opacity
  0.1 ↔ 0.38, 1.6 s, ease-in-out, repeat).
- **Reduce Motion** (`useReducedMotion()`): replace movement with instant value changes or short
  fades; no halo pulse, no stagger.
- Only animate transforms, opacity and SVG geometry; no layout (width/height) animations of
  containers.
- No animation on anything repeated constantly by the user (tab taps, segmented-control switches
  beyond the control's native behaviour).

---

## 8. Milestones and acceptance criteria

1. **Scaffold + native module**
   - Dev build runs on simulator and a physical iPhone.
   - `getDeviceInfo()` and `getSnapshot()` return the contract shape; events fire.
   - Step-1 verification done and documented.
2. **Dashboard**
   - All cards render with live data; unavailable metrics are hidden, never faked.
   - Thermal state changes reflect within 1 s (test with Xcode → Devices and Simulators → select
     device → **Device Conditions → Thermal State**).
   - Low Power Mode toggle in Control Center updates the badge immediately.
   - Polling stops when backgrounded (verify with a log) and resumes on foreground.
3. **Timeline + persistence**
   - Sessions, thermal events and battery samples persist across launches; 7-day pruning works.
   - Time-at-state numbers add up to total foreground time.
4. **Settings + polish**
   - Appearance override, interval, clear history.
   - Motion per §7; Reduce Motion respected; Dynamic Type doesn't break layouts (cards grow).
   - VoiceOver: dial exposes "Thermal state: Fair" etc.; bars expose their percentages.
5. **Release (optional)**
   - Privacy manifest per §4; no required-reason APIs beyond disk space.
   - App Store description must not claim temperature readings.
   - Optional stretch: WidgetKit widget (thermal state + battery) via an Expo config plugin for
     Apple targets; refreshes no more than every ~15 minutes.

---

## 9. Pitfalls

- Battery values are `-1` / `.unknown` in the Simulator — handle `null` everywhere.
- `host_processor_info` leaks memory if the returned array isn't `vm_deallocate`d.
- Interface byte counters are 32-bit; handle wrap-around.
- Battery notifications and `UIDevice` access must be on the main thread.
- Don't block the JS thread: keep `getSnapshot()` cheap (< 1 ms); no disk I/O inside it.
- Never present the thermal dial with numbers, degrees, or a percentage.
