/**
 * Building blocks shared by the dashboard and the menu bar panel: grouped
 * sections, labelled metric rows with thin bars, and history sparklines.
 */

import { useId, useRef, type ComponentProps, type CSSProperties, type ReactNode } from "react";
import { Text } from "@glaze/core/components";
import { cn } from "@glaze/core/utils";

import { useMountMotion, useSpring } from "../lib/motion";

type TextColor = ComponentProps<typeof Text>["color"];

const ENTER_STAGGER_MS = 40;
const BAR_SPRING = { duration: 0.45, precision: 0.05, from: 0 };

/** Entrance props for a card: fades up once on mount, staggered by `order`. */
export function useEnter(order: number | undefined): {
  className?: string;
  style?: CSSProperties;
} {
  const play = useMountMotion() && order !== undefined;
  if (!play) return {};
  return {
    className: "motion-enter",
    style: { animationDelay: `${order * ENTER_STAGGER_MS}ms` },
  };
}

export function Section({
  title,
  meta,
  accessory,
  children,
  className,
  order,
}: {
  title: string;
  meta?: ReactNode;
  accessory?: ReactNode;
  children: ReactNode;
  className?: string;
  /** Position in the launch stagger; omit for no entrance. */
  order?: number;
}) {
  const enter = useEnter(order);

  return (
    <section
      className={cn(
        "flex min-w-0 flex-col gap-3 rounded-card bg-well p-4",
        enter.className,
        className,
      )}
      style={enter.style}
    >
      <header className="flex min-w-0 items-center justify-between gap-3">
        <div className="flex min-w-0 items-center gap-2">
          <Text variant="strong" truncate>
            {title}
          </Text>
          {accessory}
        </div>
        {meta ? (
          <Text variant="small" color="tertiary" className="shrink-0 tabular-nums">
            {meta}
          </Text>
        ) : null}
      </header>
      {children}
    </section>
  );
}

export function Subheading({ children }: { children: ReactNode }) {
  return (
    <Text variant="small-strong" color="tertiary" className="pt-1">
      {children}
    </Text>
  );
}

/** Thin rounded meter; `marker` draws a tick at a second position (e.g. a fan target). */
export function Bar({
  ratio,
  color,
  marker,
}: {
  ratio: number;
  color: string;
  marker?: number | null;
}) {
  const width = (Number.isFinite(ratio) ? Math.min(1, Math.max(0, ratio)) : 0) * 100;
  const markerAt =
    marker === null || marker === undefined ? null : Math.min(1, Math.max(0, marker));

  // Fill and marker positions are spring-driven and written straight to the DOM.
  // The fill is clipped rather than resized so its rounded ends never squash.
  const fillRef = useRef<HTMLDivElement>(null);
  const markerRef = useRef<HTMLDivElement>(null);
  useSpring(
    width,
    (value) => {
      if (fillRef.current) {
        fillRef.current.style.clipPath = `inset(0 ${(100 - value).toFixed(2)}% 0 0 round 999px)`;
      }
    },
    BAR_SPRING,
  );
  useSpring(
    (markerAt ?? 0) * 100,
    (value) => {
      if (markerRef.current) markerRef.current.style.left = `calc(${value.toFixed(2)}% - 1px)`;
    },
    BAR_SPRING,
  );

  return (
    <div className="relative h-1.5 w-full min-w-0 rounded-pill bg-control">
      <div
        ref={fillRef}
        className="motion-color absolute inset-0 rounded-pill"
        style={{ background: color }}
      />
      <div
        ref={markerRef}
        className="absolute -top-1 h-3.5 w-0.5 rounded-pill transition-opacity duration-200"
        style={{ opacity: markerAt === null ? 0 : 1, background: "var(--fg-60)" }}
      />
    </div>
  );
}

export function MetricRow({
  label,
  value,
  ratio,
  color = "var(--blue)",
  marker,
  valueColor,
  compact = false,
}: {
  label: string;
  value: ReactNode;
  ratio?: number;
  color?: string;
  marker?: number | null;
  valueColor?: TextColor;
  compact?: boolean;
}) {
  if (ratio === undefined) {
    return (
      <div className="flex min-w-0 items-baseline justify-between gap-3">
        <Text color="secondary" truncate>
          {label}
        </Text>
        <Text color={valueColor} className="shrink-0 tabular-nums">
          {value}
        </Text>
      </div>
    );
  }

  return (
    <div
      className={cn(
        "grid min-w-0 items-center gap-3",
        compact ? "grid-cols-[60px_minmax(0,1fr)_auto]" : "grid-cols-[104px_minmax(0,1fr)_auto]",
      )}
    >
      <Text color="secondary" truncate>
        {label}
      </Text>
      <Bar ratio={ratio} color={color} marker={marker} />
      <Text
        color={valueColor}
        className={cn("text-right tabular-nums", compact ? "min-w-10" : "min-w-[76px]")}
      >
        {value}
      </Text>
    </div>
  );
}

const SPARK_WIDTH = 300;

export function Sparkline({
  values,
  color,
  height = 36,
  floor,
}: {
  values: Array<number | null>;
  color: string;
  height?: number;
  /** Pin the bottom of the scale (e.g. 0 for load) instead of fitting to the data. */
  floor?: number;
}) {
  const id = useId().replace(/:/g, "");
  const fadeIn = useMountMotion();

  const points: Array<[number, number]> = [];
  values.forEach((value, index) => {
    if (value !== null && Number.isFinite(value)) points.push([index, value]);
  });

  if (points.length < 2) {
    return <div className="w-full rounded-control bg-control-subtle" style={{ height }} />;
  }

  const numbers = points.map(([, value]) => value);
  let low = floor ?? Math.min(...numbers);
  let high = Math.max(...numbers);
  if (high - low < 1e-6) high = low + 1;
  const padding = (high - low) * 0.12;
  high += padding;
  if (floor === undefined) low -= padding;

  const lastIndex = Math.max(1, values.length - 1);
  const x = (index: number) => (index / lastIndex) * SPARK_WIDTH;
  const y = (value: number) => height - 2 - ((value - low) / (high - low)) * (height - 4);

  const line = points
    .map(
      ([index, value], order) =>
        `${order === 0 ? "M" : "L"} ${x(index).toFixed(1)} ${y(value).toFixed(1)}`,
    )
    .join(" ");
  const first = x(points[0][0]).toFixed(1);
  const last = x(points[points.length - 1][0]).toFixed(1);
  const area = `${line} L ${last} ${height} L ${first} ${height} Z`;

  return (
    <svg
      viewBox={`0 0 ${SPARK_WIDTH} ${height}`}
      preserveAspectRatio="none"
      className={cn("block w-full", fadeIn && "motion-fade")}
      style={{ height }}
      aria-hidden
    >
      <defs>
        <linearGradient id={id} x1="0" y1="0" x2="0" y2="1">
          <stop offset="0" style={{ stopColor: color, stopOpacity: 0.22 }} />
          <stop offset="1" style={{ stopColor: color, stopOpacity: 0 }} />
        </linearGradient>
      </defs>
      <path d={area} fill={`url(#${id})`} />
      <path
        d={line}
        fill="none"
        strokeWidth="1.5"
        strokeLinejoin="round"
        strokeLinecap="round"
        vectorEffect="non-scaling-stroke"
        style={{ stroke: color }}
      />
    </svg>
  );
}
