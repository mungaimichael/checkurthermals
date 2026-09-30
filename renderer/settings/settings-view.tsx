import { useEffect } from "react";

import {
  Button,
  Field,
  FieldSet,
  ScrollArea,
  SegmentedControl,
  SegmentedControlItem,
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
  Switch,
  Text,
} from "@glaze/core/components";
import { useTheme } from "@glaze/core/hooks";

import {
  installFanHelper,
  uninstallFanHelper,
  useFanControl,
  useMetrics,
  updateSettings,
  type FanHelperStatus,
  type Appearance,
  type MenuBarMetric,
  type TemperatureUnit,
} from "../lib/metrics";

const INTERVALS: Array<{ value: string; label: string }> = [
  { value: "500", label: "0.5 seconds" },
  { value: "1000", label: "1 second" },
  { value: "2000", label: "2 seconds" },
  { value: "3000", label: "3 seconds" },
  { value: "5000", label: "5 seconds" },
];

const MENU_BAR_METRICS: Array<{ value: MenuBarMetric; label: string }> = [
  { value: "cpuTemp", label: "CPU temperature" },
  { value: "maxTemp", label: "Hottest sensor" },
  { value: "cpuUsage", label: "CPU load" },
  { value: "cpuPower", label: "CPU power" },
  { value: "packagePower", label: "Package power" },
  { value: "fanRpm", label: "Fan speed" },
  { value: "memory", label: "Memory used" },
  { value: "none", label: "Icon only" },
];

const HELPER_STATUS: Record<FanHelperStatus, string> = {
  unsupported: "Not needed",
  notInstalled: "Not installed",
  installing: "Installing…",
  starting: "Starting…",
  ready: "Installed",
  outdated: "Needs update",
  error: "Not responding",
};

export function SettingsView() {
  useTheme();
  const { settings, info } = useMetrics();
  const fanControl = useFanControl();
  const helperBusy = fanControl.helper === "installing" || fanControl.helper === "starting";

  // Close on Escape, unless an interactive element or a popover has focus.
  useEffect(() => {
    const handleKeyDown = (event: KeyboardEvent) => {
      if (event.key !== "Escape" || event.defaultPrevented) return;

      const element = document.activeElement;
      if (
        element instanceof HTMLInputElement ||
        element instanceof HTMLTextAreaElement ||
        element instanceof HTMLSelectElement ||
        (element instanceof HTMLElement && element.isContentEditable)
      ) {
        return;
      }

      if (document.querySelector("[data-radix-popper-content-wrapper]")) return;

      event.preventDefault();
      void window.glazeAPI.glaze.ipc.invoke("window:closeSettings");
    };

    window.addEventListener("keydown", handleKeyDown);
    return () => window.removeEventListener("keydown", handleKeyDown);
  }, []);

  return (
    <ScrollArea className="h-full" title="Settings">
      <div className="mb-8 flex flex-col gap-8 px-4">
        <FieldSet title="Appearance" description="How the dashboard and menu bar panel look.">
          <Field label="Appearance">
            <SegmentedControl
              aria-label="Appearance"
              value={settings.appearance}
              onValueChange={(value: string) => {
                if (value) updateSettings({ appearance: value as Appearance });
              }}
            >
              <SegmentedControlItem value="system">System</SegmentedControlItem>
              <SegmentedControlItem value="light">Light</SegmentedControlItem>
              <SegmentedControlItem value="dark">Dark</SegmentedControlItem>
            </SegmentedControl>
          </Field>
          <Field label="Temperature unit">
            <SegmentedControl
              aria-label="Temperature unit"
              value={settings.temperatureUnit}
              onValueChange={(value: string) => {
                if (value) updateSettings({ temperatureUnit: value as TemperatureUnit });
              }}
            >
              <SegmentedControlItem value="C">Celsius</SegmentedControlItem>
              <SegmentedControlItem value="F">Fahrenheit</SegmentedControlItem>
            </SegmentedControl>
          </Field>
        </FieldSet>

        <FieldSet title="Sampling" description="How often the sensors are read.">
          <Field label="Refresh interval">
            <Select
              value={String(settings.intervalMs)}
              onValueChange={(value) => updateSettings({ intervalMs: Number(value) })}
            >
              <SelectTrigger size="small" variant="transparent">
                <SelectValue />
              </SelectTrigger>
              <SelectContent>
                {INTERVALS.map((option) => (
                  <SelectItem key={option.value} value={option.value}>
                    {option.label}
                  </SelectItem>
                ))}
              </SelectContent>
            </Select>
          </Field>
        </FieldSet>

        <FieldSet title="Menu bar" description="The readout beside the clock.">
          <Field label="Show in menu bar">
            <Switch
              checked={settings.showMenuBarIcon}
              onCheckedChange={(checked) => updateSettings({ showMenuBarIcon: checked })}
            />
          </Field>
          <Field label="Readout" disabled={!settings.showMenuBarIcon}>
            <Select
              value={settings.menuBarMetric}
              disabled={!settings.showMenuBarIcon}
              onValueChange={(value) => updateSettings({ menuBarMetric: value as MenuBarMetric })}
            >
              <SelectTrigger size="small" variant="transparent">
                <SelectValue />
              </SelectTrigger>
              <SelectContent>
                {MENU_BAR_METRICS.map((option) => (
                  <SelectItem key={option.value} value={option.value}>
                    {option.label}
                  </SelectItem>
                ))}
              </SelectContent>
            </Select>
          </Field>
        </FieldSet>

        {info?.hasFans ? (
          <FieldSet
            title="Fan control"
            description="Manual and Curve fan modes use a small helper with administrator rights. Fans return to automatic whenever the app quits."
          >
            <Field label="Helper" description={HELPER_STATUS[fanControl.helper]}>
              {fanControl.helper === "ready" ? (
                <Button size="small" onClick={uninstallFanHelper}>
                  Remove Helper…
                </Button>
              ) : (
                <Button size="small" disabled={helperBusy} onClick={installFanHelper}>
                  {fanControl.helper === "outdated" ? "Update Helper…" : "Install Helper…"}
                </Button>
              )}
            </Field>
            {fanControl.error ? (
              <Text variant="small" color="red">
                {fanControl.error}
              </Text>
            ) : null}
          </FieldSet>
        ) : null}

        {info ? (
          <Text variant="small" color="tertiary">
            {info.chip} · {info.osVersion} · {info.sensorCount} thermal sensors · Readings come
            straight from the hardware counters powermetrics uses, with no administrator password.
          </Text>
        ) : null}
      </div>
    </ScrollArea>
  );
}
