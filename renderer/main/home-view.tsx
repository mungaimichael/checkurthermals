import { useRef, type ReactNode } from "react";
import { Settings2 } from "lucide-react";

import {
  Badge,
  Button,
  ScrollArea,
  Status,
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
  Text,
  Tooltip,
  TooltipContent,
  TooltipTrigger,
} from "@glaze/core/components";

import { cn } from "@glaze/core/utils";

import { Dial } from "../components/dial";
import {
  Bar,
  MetricRow,
  Section,
  Sparkline,
  Subheading,
  useEnter,
} from "../components/dashboard";
import { FanControls } from "../components/fan-controls";
import { OnboardingView } from "./onboarding-view";
import { SpinningFan, Swap } from "../components/motion";
import {
  aggregateSensors,
  clockHeadroom,
  clusterLabel,
  formatBytes,
  formatFrequency,
  formatPercent,
  formatRate,
  formatRpm,
  formatTemperature,
  formatUptime,
  formatWatts,
  historyMinutes,
  loadTone,
  niceCeiling,
  pressureInfo,
  sensorGroupLabel,
  temperatureTextColor,
  TEMPERATURE_SCALE,
  thermalStateLabel,
  toDisplayTemperature,
  toneColor,
  useMetrics,
  valueRange,
  type FanReading,
  type AppSettings,
  type HistoryPoint,
  type Sample,
  type StaticInfo,
  type TemperatureUnit,
} from "../lib/metrics";
import { useSpring } from "../lib/motion";

const CPU_COLOR = toneColor("blue");
const GPU_COLOR = toneColor("purple");
const ANE_COLOR = toneColor("magenta");
const DRAM_COLOR = toneColor("green");
const PACKAGE_COLOR = toneColor("orange");

function openSettings() {
  void window.glazeAPI.glaze.ipc.invoke("window:openSettings");
}

function hardwareLine(info: StaticInfo | null): string {
  if (!info) return "Reading hardware…";
  const cores = `${info.performanceCores}P + ${info.efficiencyCores}E CPU`;
  const gpu = info.gpuCores ? ` · ${info.gpuCores}-core GPU` : "";
  return `${cores}${gpu} · ${formatBytes(info.memoryBytes)} memory`;
}

// ── Hero dials ────────────────────────────────────────────────────────

function formatWholeNumber(value: number): string {
  return Math.round(value).toString();
}

function formatPowerNumeral(watts: number): string {
  return watts < 10 ? watts.toFixed(1) : Math.round(watts).toString();
}

function DialCard({
  title,
  children,
  footer,
  order,
}: {
  title: string;
  children: ReactNode;
  footer: ReactNode;
  order: number;
}) {
  const enter = useEnter(order);

  return (
    <section
      className={cn(
        "flex min-w-0 flex-col items-center gap-1 rounded-card bg-well px-4 pt-4 pb-5",
        enter.className,
      )}
      style={enter.style}
    >
      <Text variant="strong" className="self-start">
        {title}
      </Text>
      <div className="w-full max-w-[210px]">{children}</div>
      <div className="flex min-w-0 flex-col items-center gap-0.5">{footer}</div>
    </section>
  );
}

function TemperatureDial({
  title,
  celsius,
  series,
  unit,
  detail,
  order,
}: {
  title: string;
  celsius: number | null;
  series: Array<number | null>;
  unit: TemperatureUnit;
  detail: string;
  order: number;
}) {
  const convert = (value: number) => toDisplayTemperature(value, unit);
  const range = valueRange(series);

  return (
    <DialCard
      title={title}
      order={order}
      footer={
        <>
          <Text variant="small" color="secondary" className="tabular-nums">
            {detail}
          </Text>
          <Swap token={range ? "range" : "collecting"}>
            <Text variant="small" color="tertiary" className="tabular-nums">
              {range
                ? `Range ${formatTemperature(range.low, unit)} – ${formatTemperature(range.high, unit)}`
                : "Collecting range…"}
            </Text>
          </Swap>
        </>
      }
    >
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
        caption={unit === "F" ? "FAHRENHEIT" : "CELSIUS"}
      />
    </DialCard>
  );
}

function PowerDial({
  sample,
  history,
  order,
}: {
  sample: Sample | null;
  history: HistoryPoint[];
  order: number;
}) {
  const range = valueRange(history.map((point) => point.packagePower));
  const scaleMax = niceCeiling(Math.max(10, (range?.high ?? 0) * 1.25));
  const watts = sample?.power.package ?? null;

  return (
    <DialCard
      title="Package power"
      order={order}
      footer={
        <>
          <Text variant="small" color="secondary" className="tabular-nums">
            {sample
              ? `CPU ${formatWatts(sample.power.cpu, 1)} W · GPU ${formatWatts(sample.power.gpu, 1)} W`
              : "Reading power…"}
          </Text>
          <Swap token={range ? "range" : "collecting"}>
            <Text variant="small" color="tertiary" className="tabular-nums">
              {range
                ? `Range ${formatWatts(range.low, 1)} – ${formatWatts(range.high, 1)} W`
                : "Collecting range…"}
            </Text>
          </Swap>
        </>
      }
    >
      <Dial
        label="Package power"
        value={watts}
        min={0}
        max={scaleMax}
        rangeLow={range?.low ?? null}
        rangeHigh={range?.high ?? null}
        display="--"
        formatValue={formatPowerNumeral}
        unit="W"
        caption={`OF ${scaleMax} W`}
      />
    </DialCard>
  );
}

// ── Throttling ────────────────────────────────────────────────────────

function ThrottlingSection({
  sample,
  history,
  order,
}: {
  sample: Sample | null;
  history: HistoryPoint[];
  order: number;
}) {
  const throttle = sample?.throttle;
  const pressure = pressureInfo(throttle?.pressureLevel);
  const throttledShare =
    history.length > 0 ? history.filter((point) => point.throttled).length / history.length : 0;
  const minutes = historyMinutes(history);

  const clocks = sample
    ? [
        ...sample.cpu.clusters.map((cluster) =>
          clockHeadroom(
            clusterLabel(cluster),
            cluster.freqMHz,
            cluster.maxFreqMHz,
            cluster.activeRatio,
            cluster.name !== "ecpu",
          ),
        ),
        clockHeadroom(
          "GPU",
          sample.gpu.freqMHz,
          sample.gpu.maxFreqMHz,
          (sample.gpu.usage ?? 0) / 100,
          true,
        ),
      ]
    : [];
  const limited = clocks.filter((clock) => clock.limited);

  let summary = sample ? pressure.summary : "Reading thermal state…";
  if (throttle?.lowPowerMode) summary += " Low Power Mode is on, which caps clock speeds.";

  return (
    <Section
      title="Throttling"
      order={order}
      accessory={
        sample ? (
          <Swap token={pressure.label}>
            <Badge color={pressure.color}>{pressure.label}</Badge>
          </Swap>
        ) : null
      }
      meta={minutes > 0 ? `Last ${minutes} min` : undefined}
    >
      <Text color="secondary">{summary}</Text>
      <div className="flex flex-col gap-2">
        <MetricRow label="Pressure level" value={sample ? pressure.label : "--"} />
        <MetricRow label="Thermal state" value={thermalStateLabel(throttle?.thermalState)} />
        <MetricRow
          label="Low Power Mode"
          value={throttle ? (throttle.lowPowerMode ? "On" : "Off") : "--"}
          valueColor={throttle?.lowPowerMode ? "orange" : undefined}
        />
        <MetricRow
          label="Time throttled"
          value={`${formatPercent(throttledShare * 100)}%`}
          ratio={throttledShare}
          color={toneColor(throttledShare > 0 ? "orange" : "green")}
        />
      </div>

      <Subheading>Clock headroom</Subheading>
      <div className="flex flex-col gap-2">
        {clocks.map((clock) => (
          <MetricRow
            key={clock.label}
            label={clock.label}
            value={
              clock.freqMHz === null
                ? "Idle"
                : `${formatFrequency(clock.freqMHz)} of ${formatFrequency(clock.maxFreqMHz)}`
            }
            ratio={clock.ratio ?? 0}
            color={toneColor(clock.limited ? "orange" : "blue")}
            valueColor={clock.limited ? "orange" : undefined}
          />
        ))}
      </div>
      <Text variant="small" color="tertiary">
        {limited.length > 0
          ? `${limited.map((clock) => clock.label).join(" and ")} ${limited.length === 1 ? "is" : "are"} busy but running well below peak clocks, a sign of thermal or power limiting.`
          : "Clocks below peak at light load are normal power saving. Throttling shows up as low clocks while the chip is busy."}
      </Text>
    </Section>
  );
}

// ── Fans ──────────────────────────────────────────────────────────────

function FanRow({ fan }: { fan: FanReading }) {
  const off = fan.rpm < 1;
  const ratio = off || fan.maxRpm <= 0 ? 0 : fan.rpm / fan.maxRpm;
  const marker =
    fan.targetRpm !== null && fan.targetRpm > 0 && fan.maxRpm > 0
      ? fan.targetRpm / fan.maxRpm
      : null;

  return (
    <div className="flex flex-col gap-2">
      <div className="flex min-w-0 items-baseline justify-between gap-3">
        <Text color="secondary" truncate>
          {fan.name}
          {off ? "" : ` · ${formatPercent(ratio * 100)}% of max`}
        </Text>
        <div className="flex shrink-0 items-center gap-1.5">
          <SpinningFan ratio={off ? 0 : ratio} className="text-tertiary" />
          <Text variant="large-strong" className="tabular-nums">
            {off ? "Off" : formatRpm(fan.rpm)}
          </Text>
        </div>
      </div>
      <Bar ratio={ratio} color={toneColor(ratio >= 0.8 ? "orange" : "blue")} marker={marker} />
      <div className="flex justify-between gap-3">
        <Text variant="small" color="tertiary" className="tabular-nums">
          Min {formatRpm(fan.minRpm)}
        </Text>
        {fan.targetRpm !== null ? (
          <Text variant="small" color="tertiary" className="tabular-nums">
            Target {fan.targetRpm < 1 ? "off" : formatRpm(fan.targetRpm)}
          </Text>
        ) : null}
        <Text variant="small" color="tertiary" className="tabular-nums">
          Max {formatRpm(fan.maxRpm)}
        </Text>
      </div>
    </div>
  );
}

function FansSection({
  sample,
  history,
  settings,
  order,
}: {
  sample: Sample | null;
  history: HistoryPoint[];
  settings: AppSettings;
  order: number;
}) {
  const fans = sample?.fans ?? [];

  if (!sample) {
    return (
      <Section title="Fans" order={order}>
        <Text color="tertiary">Reading fans…</Text>
      </Section>
    );
  }

  if (fans.length === 0) {
    return (
      <Section title="Fans" meta="None reported" order={order}>
        <Text color="secondary">
          No fans reported. This Mac either cools passively or its fan controller isn't readable.
        </Text>
      </Section>
    );
  }

  const allOff = fans.every((fan) => fan.rpm < 1);
  const manual = fans.some((fan) => fan.mode === "manual");

  return (
    <Section
      title="Fans"
      order={order}
      accessory={
        <Badge color={manual ? "orange" : "secondary"}>{manual ? "Manual" : "Automatic"}</Badge>
      }
      meta={`${fans.length} fan${fans.length === 1 ? "" : "s"}`}
    >
      <FanControls sample={sample} settings={settings} />
      {fans.map((fan) => (
        <FanRow key={fan.name} fan={fan} />
      ))}
      <Sparkline values={history.map((point) => point.fanRpm)} color={CPU_COLOR} floor={0} />
      {allOff ? (
        <Text variant="small" color="tertiary">
          The fans are stopped. Apple silicon keeps them off until the chip actually needs cooling.
        </Text>
      ) : null}
    </Section>
  );
}

// ── Processor ─────────────────────────────────────────────────────────

function CoreMeter({ level, color }: { level: number; color: string }) {
  const fillRef = useRef<HTMLDivElement>(null);
  useSpring(
    level,
    (value) => {
      if (fillRef.current) fillRef.current.style.transform = `scaleY(${(value / 100).toFixed(4)})`;
    },
    { duration: 0.45, precision: 0.05, from: 0 },
  );

  return (
    <div className="relative h-12 w-full overflow-hidden rounded-control bg-control">
      <div
        ref={fillRef}
        className="motion-color absolute inset-0 origin-bottom"
        style={{ background: color }}
      />
    </div>
  );
}

function CoreGrid({ cores, efficiencyCores }: { cores: number[]; efficiencyCores: number }) {
  const columns = Math.min(cores.length, 12);

  return (
    <div
      className="grid gap-1.5"
      style={{ gridTemplateColumns: `repeat(${columns}, minmax(0, 1fr))` }}
    >
      {cores.map((usage, index) => {
        const isEfficiency = index < efficiencyCores;
        const name =
          efficiencyCores === 0
            ? `${index + 1}`
            : isEfficiency
              ? `E${index + 1}`
              : `P${index - efficiencyCores + 1}`;
        const level = Math.min(100, Math.max(0, usage));

        return (
          <Tooltip key={index}>
            <TooltipTrigger asChild>
              <div className="flex min-w-0 flex-col items-center gap-1">
                <CoreMeter level={level} color={toneColor(loadTone(usage))} />
                <Text variant="small" color="tertiary">
                  {name}
                </Text>
              </div>
            </TooltipTrigger>
            <TooltipContent>
              {isEfficiency ? "Efficiency" : "Performance"} core · {formatPercent(usage)}%
            </TooltipContent>
          </Tooltip>
        );
      })}
    </div>
  );
}

function ProcessorSection({
  sample,
  info,
  history,
  order,
}: {
  sample: Sample | null;
  info: StaticInfo | null;
  history: HistoryPoint[];
  order: number;
}) {
  const cores = sample?.cpu.cores ?? [];

  return (
    <Section
      title="Processor"
      order={order}
      meta={
        sample
          ? `Load ${sample.loadAverage.map((value) => value.toFixed(2)).join(" · ")}`
          : undefined
      }
    >
      <div className="flex flex-col gap-2">
        <MetricRow
          label="Total"
          value={`${formatPercent(sample?.cpu.usage)}%`}
          ratio={(sample?.cpu.usage ?? 0) / 100}
          color={toneColor(loadTone(sample?.cpu.usage))}
        />
        <MetricRow
          label="User · System"
          value={
            sample ? `${formatPercent(sample.cpu.user)}% · ${formatPercent(sample.cpu.sys)}%` : "--"
          }
        />
        {sample?.cpu.clusters.map((cluster) => (
          <MetricRow
            key={cluster.name}
            label={clusterLabel(cluster)}
            value={`${formatPercent(cluster.activeRatio * 100)}% · ${formatFrequency(cluster.freqMHz)}`}
            ratio={cluster.activeRatio}
            color={CPU_COLOR}
          />
        ))}
      </div>
      <Sparkline values={history.map((point) => point.cpuUsage)} color={CPU_COLOR} floor={0} />
      {cores.length > 0 ? (
        <>
          <Subheading>Per core</Subheading>
          <CoreGrid cores={cores} efficiencyCores={info?.efficiencyCores ?? 0} />
        </>
      ) : null}
    </Section>
  );
}

// ── Graphics, power, memory, battery, activity ────────────────────────

function GraphicsSection({
  sample,
  info,
  history,
  unit,
  order,
}: {
  sample: Sample | null;
  info: StaticInfo | null;
  history: HistoryPoint[];
  unit: TemperatureUnit;
  order: number;
}) {
  return (
    <Section
      title="Graphics"
      order={order}
      meta={info?.gpuCores ? `${info.gpuCores} cores` : undefined}
    >
      <div className="flex flex-col gap-2">
        <MetricRow
          label="Utilisation"
          value={`${formatPercent(sample?.gpu.usage)}%`}
          ratio={(sample?.gpu.usage ?? 0) / 100}
          color={GPU_COLOR}
        />
        <MetricRow
          label="Frequency"
          value={`${formatFrequency(sample?.gpu.freqMHz)} of ${formatFrequency(sample?.gpu.maxFreqMHz)}`}
        />
        <MetricRow label="Temperature" value={formatTemperature(sample?.temps.gpu, unit, 1)} />
        <MetricRow label="Power" value={`${formatWatts(sample?.power.gpu)} W`} />
      </div>
      <Sparkline values={history.map((point) => point.gpuUsage)} color={GPU_COLOR} floor={0} />
    </Section>
  );
}

function PowerSection({
  sample,
  history,
  order,
}: {
  sample: Sample | null;
  history: HistoryPoint[];
  order: number;
}) {
  if (sample && sample.power.package === null) {
    return (
      <Section title="Power" meta="Unavailable" order={order}>
        <Text color="secondary">The energy counters could not be read on this Mac.</Text>
      </Section>
    );
  }

  const packageWatts = sample?.power.package ?? 0;
  const share = (watts: number | null | undefined) =>
    packageWatts > 0 && watts !== null && watts !== undefined ? watts / packageWatts : 0;

  return (
    <Section
      title="Power"
      order={order}
      meta={`${formatWatts(sample?.power.package)} W package`}
    >
      <div className="flex flex-col gap-2">
        <MetricRow
          label="CPU"
          value={`${formatWatts(sample?.power.cpu)} W`}
          ratio={share(sample?.power.cpu)}
          color={CPU_COLOR}
        />
        <MetricRow
          label="GPU"
          value={`${formatWatts(sample?.power.gpu)} W`}
          ratio={share(sample?.power.gpu)}
          color={GPU_COLOR}
        />
        <MetricRow
          label="Neural Engine"
          value={`${formatWatts(sample?.power.ane)} W`}
          ratio={share(sample?.power.ane)}
          color={ANE_COLOR}
        />
        <MetricRow
          label="Memory"
          value={`${formatWatts(sample?.power.dram)} W`}
          ratio={share(sample?.power.dram)}
          color={DRAM_COLOR}
        />
        {sample?.power.system !== null && sample?.power.system !== undefined ? (
          <MetricRow label="Whole system" value={`${formatWatts(sample.power.system)} W`} />
        ) : null}
      </div>
      <Sparkline
        values={history.map((point) => point.packagePower)}
        color={PACKAGE_COLOR}
        floor={0}
      />
    </Section>
  );
}

function MemorySection({ sample, order }: { sample: Sample | null; order: number }) {
  const memory = sample?.memory;
  const usedRatio = memory && memory.total > 0 ? memory.used / memory.total : 0;

  return (
    <Section
      title="Memory"
      order={order}
      meta={memory ? `${formatBytes(memory.used)} of ${formatBytes(memory.total)}` : undefined}
    >
      <div className="flex flex-col gap-2">
        <MetricRow
          label="Used"
          value={`${formatPercent(usedRatio * 100)}%`}
          ratio={usedRatio}
          color={toneColor(loadTone(usedRatio * 100))}
        />
        <MetricRow
          label="Pressure"
          value={`${formatPercent(memory?.pressure)}%`}
          ratio={(memory?.pressure ?? 0) / 100}
          color={toneColor(loadTone(memory?.pressure))}
        />
        <MetricRow label="App memory" value={formatBytes(memory?.appMemory ?? 0)} />
        <MetricRow label="Wired" value={formatBytes(memory?.wired ?? 0)} />
        <MetricRow label="Compressed" value={formatBytes(memory?.compressed ?? 0)} />
        <MetricRow label="Cached files" value={formatBytes(memory?.cached ?? 0)} />
        <MetricRow
          label="Swap"
          value={
            memory ? `${formatBytes(memory.swapUsed)} of ${formatBytes(memory.swapTotal)}` : "--"
          }
        />
      </div>
    </Section>
  );
}

function BatterySection({
  sample,
  unit,
  order,
}: {
  sample: Sample;
  unit: TemperatureUnit;
  order: number;
}) {
  const battery = sample.battery;
  if (!battery) return null;

  const state = battery.charging
    ? "Charging"
    : battery.externalPower
      ? "On power adapter"
      : "On battery";

  return (
    <Section title="Battery" meta={state} order={order}>
      <div className="flex flex-col gap-2">
        <MetricRow
          label="Charge"
          value={`${formatPercent(battery.percent)}%`}
          ratio={(battery.percent ?? 0) / 100}
          color={toneColor((battery.percent ?? 100) < 20 ? "red" : "green")}
        />
        <MetricRow label="Draw" value={`${formatWatts(battery.watts)} W`} />
        <MetricRow label="Temperature" value={formatTemperature(battery.temperature, unit, 1)} />
        <MetricRow label="Health" value={`${formatPercent(battery.healthPercent, 1)}%`} />
        <MetricRow label="Cycle count" value={battery.cycleCount ?? "--"} />
      </div>
    </Section>
  );
}

function ActivitySection({ sample, order }: { sample: Sample | null; order: number }) {
  return (
    <Section
      title="Activity"
      order={order}
      meta={sample ? `Up ${formatUptime(sample.uptimeSeconds)}` : undefined}
    >
      <div className="flex flex-col gap-2">
        <MetricRow label="Network in" value={formatRate(sample?.network.readBytes ?? 0)} />
        <MetricRow label="Network out" value={formatRate(sample?.network.writeBytes ?? 0)} />
        <MetricRow label="Disk read" value={formatRate(sample?.disk.readBytes ?? 0)} />
        <MetricRow label="Disk write" value={formatRate(sample?.disk.writeBytes ?? 0)} />
      </div>
    </Section>
  );
}

function SensorsSection({
  sample,
  unit,
  isLoading,
  order,
}: {
  sample: Sample | null;
  unit: TemperatureUnit;
  isLoading: boolean;
  order: number;
}) {
  const rows = aggregateSensors(sample?.sensors ?? []);

  return (
    <Section
      title="Thermal sensors"
      order={order}
      meta={sample ? `${rows.length} reporting` : isLoading ? "Loading" : undefined}
    >
      {rows.length > 0 ? (
        <Table>
          <TableHeader>
            <TableRow>
              <TableHead>Sensor</TableHead>
              <TableHead>Group</TableHead>
              <TableHead className="text-right">Reading</TableHead>
            </TableRow>
          </TableHeader>
          <TableBody>
            {rows.map((sensor) => (
              <TableRow key={sensor.name}>
                <TableCell>
                  <Text>{sensor.name}</Text>
                </TableCell>
                <TableCell>
                  <Text color="tertiary">{sensorGroupLabel(sensor.group)}</Text>
                </TableCell>
                <TableCell className="text-right">
                  <Text
                    color={temperatureTextColor(sensor.value)}
                    className="motion-color tabular-nums"
                  >
                    {formatTemperature(sensor.value, unit, 1)}
                  </Text>
                </TableCell>
              </TableRow>
            ))}
          </TableBody>
        </Table>
      ) : (
        <Text color="secondary">No thermal sensors are reporting on this Mac.</Text>
      )}
    </Section>
  );
}

// ── View ──────────────────────────────────────────────────────────────

export function HomeView() {
  const { info, settings, sample, history, status, isLoading } = useMetrics();
  const unit = settings.temperatureUnit;
  const live = status.running && sample !== null;

  // Hold off until saved settings arrive so returning users never see the welcome flash.
  if (isLoading) return <div className="h-full" />;
  if (!settings.onboardingComplete) return <OnboardingView />;

  return (
    <ScrollArea
      className="h-full"
      title={info?.chip ?? "This Mac"}
      subtitle={hardwareLine(info)}
      actions={
        <>
          <Swap token={status.error ? "error" : live ? "live" : "starting"}>
            <Status variant={status.error ? "error" : live ? "success" : "loading"}>
              {status.error ? "Stopped" : live ? "Live" : "Starting"}
            </Status>
          </Swap>
          <Tooltip>
            <TooltipTrigger asChild>
              <Button iconOnly aria-label="Settings" onClick={openSettings}>
                <Settings2 />
              </Button>
            </TooltipTrigger>
            <TooltipContent side="bottom">Settings</TooltipContent>
          </Tooltip>
        </>
      }
    >
      <div className="flex flex-col gap-4 px-5 pb-6">
        {status.error ? (
          <Text color="red">
            {status.error}
          </Text>
        ) : null}

        <div className="grid grid-cols-3 gap-4">
          <TemperatureDial
            title="CPU"
            celsius={sample?.temps.cpu ?? null}
            series={history.map((point) => point.cpuTemp)}
            unit={unit}
            order={0}
            detail={`Hottest core ${formatTemperature(sample?.temps.cpuMax, unit)}`}
          />
          <TemperatureDial
            title="GPU"
            celsius={sample?.temps.gpu ?? null}
            series={history.map((point) => point.gpuTemp)}
            unit={unit}
            order={1}
            detail={`SoC ${formatTemperature(sample?.temps.soc, unit)} · Hottest ${formatTemperature(sample?.temps.max, unit)}`}
          />
          <PowerDial sample={sample} history={history} order={2} />
        </div>

        <div className="grid grid-cols-1 items-start gap-4 lg:grid-cols-2">
          <div className="flex min-w-0 flex-col gap-4">
            <ThrottlingSection sample={sample} history={history} order={3} />
            <ProcessorSection sample={sample} info={info} history={history} order={4} />
            <PowerSection sample={sample} history={history} order={5} />
          </div>
          <div className="flex min-w-0 flex-col gap-4">
            <FansSection sample={sample} history={history} settings={settings} order={3} />
            <GraphicsSection
              sample={sample}
              info={info}
              history={history}
              unit={unit}
              order={4}
            />
            <MemorySection sample={sample} order={5} />
            {sample ? <BatterySection sample={sample} unit={unit} order={6} /> : null}
            <ActivitySection sample={sample} order={7} />
          </div>
        </div>

        <SensorsSection sample={sample} unit={unit} isLoading={isLoading} order={8} />
      </div>
    </ScrollArea>
  );
}
