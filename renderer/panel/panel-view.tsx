/**
 * Menu bar dropdown: the same live stream as the dashboard, condensed to a
 * 320px column with quick actions.
 */

import {
  Badge,
  Button,
  ScrollArea,
  Text,
  Toolbar,
  ToolbarActions,
  ToolbarContent,
  ToolbarDescription,
  ToolbarTitle,
} from "@glaze/core/components";
import { useTheme } from "@glaze/core/hooks";

import { Dial } from "../components/dial";
import { MetricRow } from "../components/dashboard";
import { Swap } from "../components/motion";
import {
  formatPercent,
  formatRpm,
  formatWatts,
  loadTone,
  pressureInfo,
  TEMPERATURE_SCALE,
  toDisplayTemperature,
  toneColor,
  useMetrics,
  valueRange,
  type FanMode,
  type TemperatureUnit,
} from "../lib/metrics";

function invoke(channel: string) {
  void window.glazeAPI.glaze.ipc.invoke(channel);
}

const FAN_MODE_LABEL: Record<FanMode, string> = {
  auto: "",
  manual: " · Manual",
  curve: " · Curve",
};

function formatWholeNumber(value: number): string {
  return Math.round(value).toString();
}

function MiniDial({
  title,
  celsius,
  series,
  unit,
}: {
  title: string;
  celsius: number | null;
  series: Array<number | null>;
  unit: TemperatureUnit;
}) {
  const convert = (value: number) => toDisplayTemperature(value, unit);
  const range = valueRange(series);

  return (
    <div className="flex min-w-0 flex-col items-center gap-1 rounded-card bg-well px-2 pt-2 pb-3">
      <div className="w-full max-w-[124px]">
        <Dial
          label={title}
          value={celsius === null ? null : convert(celsius)}
          min={convert(TEMPERATURE_SCALE.min)}
          max={convert(TEMPERATURE_SCALE.max)}
          rangeLow={range ? convert(range.low) : null}
          rangeHigh={range ? convert(range.high) : null}
          display="--"
          formatValue={formatWholeNumber}
          unit="°"
        />
      </div>
      <Text variant="small-strong" color="secondary">
        {title}
      </Text>
    </div>
  );
}

export function PanelView() {
  useTheme();
  const { info, settings, sample, history, status } = useMetrics();

  const unit = settings.temperatureUnit;
  const pressure = pressureInfo(sample?.throttle.pressureLevel);
  const memoryRatio =
    sample && sample.memory.total > 0 ? sample.memory.used / sample.memory.total : 0;
  const fans = sample?.fans ?? [];
  const fanRpm = fans.length > 0 ? Math.max(...fans.map((fan) => fan.rpm)) : null;

  return (
    <ScrollArea
      className="h-full"
      toolbar={
        <Toolbar inset="none">
          <ToolbarContent>
            <ToolbarTitle>{info?.chip ?? "This Mac"}</ToolbarTitle>
            <ToolbarDescription>
              {sample?.throttle.lowPowerMode ? "Low Power Mode on" : "Live readings"}
            </ToolbarDescription>
          </ToolbarContent>
          <ToolbarActions>
            {sample ? (
              <Swap token={pressure.label}>
                <Badge color={pressure.color}>{pressure.label}</Badge>
              </Swap>
            ) : null}
          </ToolbarActions>
        </Toolbar>
      }
    >
      <div className="flex flex-col gap-3 px-3 pb-3">
        <div className="grid grid-cols-2 gap-3">
          <MiniDial
            title="CPU"
            celsius={sample?.temps.cpu ?? null}
            series={history.map((point) => point.cpuTemp)}
            unit={unit}
          />
          <MiniDial
            title="GPU"
            celsius={sample?.temps.gpu ?? null}
            series={history.map((point) => point.gpuTemp)}
            unit={unit}
          />
        </div>

        <div className="flex flex-col gap-2 rounded-card bg-well p-3">
          <MetricRow
            compact
            label="CPU"
            value={`${formatPercent(sample?.cpu.usage)}%`}
            ratio={(sample?.cpu.usage ?? 0) / 100}
            color={toneColor(loadTone(sample?.cpu.usage))}
          />
          <MetricRow
            compact
            label="GPU"
            value={`${formatPercent(sample?.gpu.usage)}%`}
            ratio={(sample?.gpu.usage ?? 0) / 100}
            color={toneColor("purple")}
          />
          <MetricRow
            compact
            label="Memory"
            value={`${formatPercent(memoryRatio * 100)}%`}
            ratio={memoryRatio}
            color={toneColor(loadTone(memoryRatio * 100))}
          />
        </div>

        <div className="flex flex-col gap-1.5 rounded-card bg-well p-3">
          <MetricRow label="Package power" value={`${formatWatts(sample?.power.package)} W`} />
          <MetricRow
            label={`${fans.length > 1 ? "Fans" : "Fan"}${FAN_MODE_LABEL[settings.fanMode]}`}
            value={fanRpm === null ? "None" : fanRpm < 1 ? "Off" : formatRpm(fanRpm)}
          />
          <MetricRow label="Thermal pressure" value={sample ? pressure.label : "--"} />
        </div>

        {status.error ? <Text color="red">{status.error}</Text> : null}

        <div className="flex flex-col gap-2">
          <Button variant="accent" onClick={() => invoke("window:showMain")}>
            Open Dashboard
          </Button>
          <div className="grid grid-cols-2 gap-2">
            <Button variant="muted" onClick={() => invoke("window:openSettings")}>
              Settings…
            </Button>
            <Button variant="muted" onClick={() => invoke("app:quitApp")}>
              Quit
            </Button>
          </div>
        </div>
      </div>
    </ScrollArea>
  );
}
