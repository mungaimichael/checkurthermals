/**
 * Fan mode picker for the dashboard's Fans section: Automatic (macOS), Manual
 * (fixed share of each fan's range), or Curve (follows temperature).
 */

import { useState } from "react";
import { ShieldCheck } from "lucide-react";

import {
  Button,
  SegmentedControl,
  SegmentedControlItem,
  Slider,
  Text,
} from "@glaze/core/components";
import { cn } from "@glaze/core/utils";

import { useEnter } from "./dashboard";
import { FanCurveEditor } from "./fan-curve";
import { Swap } from "./motion";
import {
  controlTemperature,
  curvePercent,
  FAN_CURVE_PRESETS,
  FAN_SAFETY_TEMP,
  fanTargetRpm,
  formatPercent,
  formatRpm,
  formatTemperature,
  installFanHelper,
  sameCurve,
  updateSettings,
  useFanControl,
  type AppSettings,
  type FanControlState,
  type FanMode,
  type Sample,
} from "../lib/metrics";

function HelperPrompt({ control }: { control: FanControlState }) {
  const enter = useEnter(0);
  const busy = control.helper === "installing" || control.helper === "starting";
  const label =
    control.helper === "outdated"
      ? "Update Helper…"
      : control.helper === "error"
        ? "Reinstall Helper…"
        : "Install Helper…";

  return (
    <div
      className={cn("flex flex-col gap-2 rounded-control bg-control-subtle p-3", enter.className)}
    >
      <div className="flex items-center gap-2">
        <ShieldCheck className="size-4 shrink-0 text-secondary" />
        <Text variant="strong">One-time setup</Text>
      </div>
      <Text variant="small" color="secondary">
        Changing fan speeds needs a small helper with administrator rights, so macOS will ask for
        your password once. The fans return to automatic whenever the app quits.
      </Text>
      {control.error ? (
        <Text variant="small" color="red">
          {control.error}
        </Text>
      ) : null}
      <Button
        variant="accent"
        size="small"
        className="self-start"
        disabled={busy}
        onClick={installFanHelper}
      >
        {busy ? "Installing…" : label}
      </Button>
    </div>
  );
}

function ManualControl({ sample, settings }: { sample: Sample; settings: AppSettings }) {
  const [draft, setDraft] = useState<{ value: number; base: number } | null>(null);
  const value =
    draft && draft.base === settings.fanManualPercent ? draft.value : settings.fanManualPercent;

  return (
    <div className="flex flex-col gap-2">
      <Slider
        aria-label="Fan speed"
        variant="filled"
        size="small"
        min={0}
        max={100}
        step={1}
        value={[value]}
        onValueChange={([next]) => setDraft({ value: next, base: settings.fanManualPercent })}
        onValueCommit={([next]) => updateSettings({ fanManualPercent: next })}
        endContent={(current: number) => `${current}%`}
      />
      <Text variant="small" color="tertiary" className="tabular-nums">
        {sample.fans.map((fan) => `${fan.name} ${formatRpm(fanTargetRpm(fan, value))}`).join(" · ")}
      </Text>
    </div>
  );
}

function CurveControl({ sample, settings }: { sample: Sample; settings: AppSettings }) {
  const unit = settings.temperatureUnit;
  const temp = controlTemperature(sample);
  const percent = temp === null ? null : temp >= FAN_SAFETY_TEMP ? 100 : curvePercent(settings.fanCurve, temp);

  return (
    <div className="flex flex-col gap-2">
      <FanCurveEditor
        curve={settings.fanCurve}
        liveTemp={temp}
        unit={unit}
        onCommit={(fanCurve) => updateSettings({ fanCurve })}
      />
      <div className="flex flex-wrap items-center justify-between gap-2">
        <Text variant="small" color="tertiary" className="tabular-nums">
          {temp === null
            ? "Waiting for a temperature reading…"
            : `Following ${formatTemperature(temp, unit)} · fans at ${formatPercent(percent)}%`}
        </Text>
        <div className="flex gap-1">
          {FAN_CURVE_PRESETS.map((preset) => (
            <Button
              key={preset.name}
              size="small"
              variant={sameCurve(preset.curve, settings.fanCurve) ? "filled" : "transparent"}
              onClick={() => updateSettings({ fanCurve: preset.curve })}
            >
              {preset.name}
            </Button>
          ))}
        </div>
      </div>
      <Text variant="small" color="tertiary">
        Drag the points, or select one and use the arrow keys. Follows the hotter of the CPU and
        GPU; above {formatTemperature(FAN_SAFETY_TEMP, unit)} the fans always run at full speed.
      </Text>
    </div>
  );
}

export function FanControls({ sample, settings }: { sample: Sample; settings: AppSettings }) {
  const control = useFanControl();
  const mode = settings.fanMode;
  const needsHelper = mode !== "auto" && control.helper !== "ready";

  return (
    <div className="flex flex-col gap-3">
      <SegmentedControl
        aria-label="Fan control"
        size="small"
        value={mode}
        onValueChange={(value: string) => {
          if (value) updateSettings({ fanMode: value as FanMode });
        }}
      >
        <SegmentedControlItem value="auto">Automatic</SegmentedControlItem>
        <SegmentedControlItem value="manual">Manual</SegmentedControlItem>
        <SegmentedControlItem value="curve">Curve</SegmentedControlItem>
      </SegmentedControl>

      <Swap token={mode}>
        <div className="flex w-full min-w-0 flex-col gap-3">
          {needsHelper ? <HelperPrompt control={control} /> : null}
          {mode === "auto" ? (
            <Text variant="small" color="tertiary">
              macOS decides fan speed. Choose Manual or Curve to spin the fans up earlier and hold
              off thermal throttling under long loads.
            </Text>
          ) : null}
          {mode === "manual" ? <ManualControl sample={sample} settings={settings} /> : null}
          {mode === "curve" ? <CurveControl sample={sample} settings={settings} /> : null}
          {!needsHelper && mode !== "auto" && control.error ? (
            <Text variant="small" color="red">
              {control.error}
            </Text>
          ) : null}
        </div>
      </Swap>
    </div>
  );
}
