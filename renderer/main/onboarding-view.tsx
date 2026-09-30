/**
 * First-run welcome. Explains what the app reads (nothing needs permission)
 * and offers the one thing that does: the fan-control helper, which macOS
 * installs behind an administrator password prompt.
 */

import { useState, type ReactNode } from "react";
import { Fan, PanelTop, ShieldCheck, Thermometer } from "lucide-react";

import { Button, Status, Text } from "@glaze/core/components";
import { cn } from "@glaze/core/utils";

import { useEnter } from "../components/dashboard";
import { Dial } from "../components/dial";
import { SpinningFan, Swap } from "../components/motion";
import {
  installFanHelper,
  TEMPERATURE_SCALE,
  toDisplayTemperature,
  updateSettings,
  useFanControl,
  useMetrics,
} from "../lib/metrics";

type Step = "welcome" | "fans";

function finish() {
  updateSettings({ onboardingComplete: true });
}

function formatWholeNumber(value: number): string {
  return Math.round(value).toString();
}

function PermissionRow({
  icon,
  title,
  description,
  status,
}: {
  icon: ReactNode;
  title: string;
  description: string;
  status: ReactNode;
}) {
  return (
    <div className="flex min-w-0 items-start gap-3 px-4 py-3">
      <div className="flex size-8 shrink-0 items-center justify-center rounded-control bg-control text-secondary">
        {icon}
      </div>
      <div className="flex min-w-0 flex-1 flex-col gap-0.5">
        <Text variant="strong">{title}</Text>
        <Text variant="small" color="secondary">
          {description}
        </Text>
      </div>
      <div className="shrink-0 pt-0.5">{status}</div>
    </div>
  );
}

function StepDots({ count, index }: { count: number; index: number }) {
  if (count < 2) return null;
  return (
    <div className="flex items-center gap-1.5" aria-hidden>
      {Array.from({ length: count }, (_, position) => (
        <span
          key={position}
          className={cn(
            "h-1.5 rounded-pill transition-[width,background-color] duration-200 ease-out",
            position === index ? "w-4 bg-accent" : "w-1.5 bg-control",
          )}
        />
      ))}
    </div>
  );
}

function WelcomeStep({ hasFans, onContinue }: { hasFans: boolean; onContinue: () => void }) {
  const { settings, sample } = useMetrics();
  const unit = settings.temperatureUnit;
  const celsius = sample?.temps.cpu ?? null;
  const convert = (value: number) => toDisplayTemperature(value, unit);

  return (
    <>
      <div className="w-[150px]">
        <Dial
          label="CPU"
          value={celsius === null ? null : convert(celsius)}
          min={convert(TEMPERATURE_SCALE.min)}
          max={convert(TEMPERATURE_SCALE.max)}
          display="--"
          formatValue={formatWholeNumber}
          unit="°"
          caption="CPU"
        />
      </div>

      <div className="flex flex-col items-center gap-2">
        <Text variant="heading1">Your Mac's thermals, live</Text>
        <Text color="secondary">
          Temperatures, power, clocks and fans, straight from the same hardware counters
          powermetrics uses, without asking for a password.
        </Text>
      </div>

      <div className="flex w-full flex-col divide-y divide-[var(--fg-5)] rounded-card bg-well text-left">
        <PermissionRow
          icon={<Thermometer className="size-4" />}
          title="Sensors and power"
          description="Die temperatures, CPU/GPU power, clock speeds, memory and battery."
          status={<Status variant="success">No permission needed</Status>}
        />
        <PermissionRow
          icon={<PanelTop className="size-4" />}
          title="Menu bar readout"
          description="A live reading beside the clock, with a quick panel."
          status={<Status variant="success">No permission needed</Status>}
        />
        {hasFans ? (
          <PermissionRow
            icon={<Fan className="size-4" />}
            title="Fan control"
            description="Set your own fan speeds or a temperature curve."
            status={<Status variant="neutral">Optional · password once</Status>}
          />
        ) : null}
      </div>

      <Button variant="accent" className="min-w-40" onClick={onContinue}>
        {hasFans ? "Continue" : "Get Started"}
      </Button>
    </>
  );
}

function FansStep() {
  const { sample } = useMetrics();
  const control = useFanControl();
  const fans = sample?.fans ?? [];
  const ratio =
    fans.length > 0
      ? Math.max(...fans.map((fan) => (fan.maxRpm > 0 && fan.rpm >= 1 ? fan.rpm / fan.maxRpm : 0)))
      : 0;

  const installed = control.helper === "ready";
  const busy = control.helper === "installing" || control.helper === "starting";

  return (
    <>
      <div className="flex size-20 items-center justify-center rounded-full bg-well text-accent">
        <SpinningFan ratio={Math.max(ratio, 0.15)} iconClassName="size-10" />
      </div>

      <div className="flex flex-col items-center gap-2">
        <Text variant="heading1">Fan control</Text>
        <Text color="secondary">
          Optional. Spin the fans up earlier than macOS does to keep the chip cooler and hold off
          throttling under long loads.
        </Text>
      </div>

      <div className="flex w-full flex-col gap-3 rounded-card bg-well p-4 text-left">
        <div className="flex items-center gap-2">
          <ShieldCheck className="size-4 shrink-0 text-secondary" />
          <Text variant="strong">What happens when you install</Text>
        </div>
        <ul className="flex list-disc flex-col gap-1.5 pl-5">
          <li>
            <Text variant="small" color="secondary">
              macOS asks for your administrator password once to install a small helper.
            </Text>
          </li>
          <li>
            <Text variant="small" color="secondary">
              The helper only accepts fan commands from your account, within each fan's hardware
              limits.
            </Text>
          </li>
          <li>
            <Text variant="small" color="secondary">
              Fans return to automatic whenever the app quits, and above 95° they always run at
              full speed.
            </Text>
          </li>
          <li>
            <Text variant="small" color="secondary">
              macOS may show a "Background Items Added" notice. You can remove the helper any time
              in Settings.
            </Text>
          </li>
        </ul>
      </div>

      <div className="flex min-h-5 flex-col items-center gap-1">
        {installed ? (
          <Swap token="installed">
            <Status variant="success">Fan helper installed</Status>
          </Swap>
        ) : null}
        {control.error ? (
          <Text variant="small" color="red">
            {control.error}
          </Text>
        ) : null}
      </div>

      {installed ? (
        <Button variant="accent" className="min-w-40" onClick={finish}>
          Get Started
        </Button>
      ) : (
        <div className="flex gap-2">
          <Button variant="muted" className="min-w-32" disabled={busy} onClick={finish}>
            Not Now
          </Button>
          <Button variant="accent" className="min-w-32" disabled={busy} onClick={installFanHelper}>
            {busy ? "Installing…" : control.helper === "outdated" ? "Update Helper…" : "Install Helper…"}
          </Button>
        </div>
      )}
    </>
  );
}

export function OnboardingView() {
  const { info } = useMetrics();
  const hasFans = info?.hasFans ?? false;
  const steps: Step[] = hasFans ? ["welcome", "fans"] : ["welcome"];
  const [step, setStep] = useState<Step>("welcome");
  const enter = useEnter(0);

  return (
    <div className="h-full overflow-y-auto">
      <div className="flex min-h-full items-center justify-center px-8 pt-16 pb-10">
        <div
          className={cn(
            "flex w-full max-w-[460px] flex-col items-center gap-6 text-center",
            enter.className,
          )}
        >
          <Swap token={step} className="w-full">
            <div className="flex w-full flex-col items-center gap-6">
              {step === "welcome" ? (
                <WelcomeStep
                  hasFans={hasFans}
                  onContinue={() => (hasFans ? setStep("fans") : finish())}
                />
              ) : (
                <FansStep />
              )}
            </div>
          </Swap>
          <StepDots count={steps.length} index={steps.indexOf(step)} />
        </div>
      </div>
    </div>
  );
}
