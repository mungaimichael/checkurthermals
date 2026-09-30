/**
 * Circular gauge modelled on a thermostat dial: a cool-to-hot gradient arc with
 * a knob at the current value, and an inner tick band that highlights the recent
 * min–max range.
 */

import { useId } from "react";
import { cn } from "@glaze/core/utils";

import { dialColor } from "../lib/metrics";
import { useAnimatedNumber, type SpringOptions } from "../lib/motion";

// A smooth, overshoot-free spring (SwiftUI's `.smooth`), sweeping in from the start on mount.
const DIAL_SPRING: SpringOptions = { duration: 0.6, bounce: 0, from: 0 };
/** Above this share of the scale the knob gets a soft pulsing halo. */
const HOT_FRACTION = 0.8;

// Angles are in SVG space (0° = east, clockwise). The dial opens at the bottom.
const START_ANGLE = 135;
const SWEEP = 270;
const TICKS = 36;

const OUTER_RADIUS = 84;
const OUTER_WIDTH = 8;
const BAND_RADIUS = 64;
const BAND_WIDTH = 14;

function clamp01(value: number): number {
  return Math.min(1, Math.max(0, value));
}

function point(radius: number, angle: number): [number, number] {
  const radians = (angle * Math.PI) / 180;
  return [100 + radius * Math.cos(radians), 100 + radius * Math.sin(radians)];
}

function arc(radius: number, from: number, to: number): string {
  const [x1, y1] = point(radius, from);
  const [x2, y2] = point(radius, to);
  const largeArc = to - from > 180 ? 1 : 0;
  return `M ${x1.toFixed(2)} ${y1.toFixed(2)} A ${radius} ${radius} 0 ${largeArc} 1 ${x2.toFixed(2)} ${y2.toFixed(2)}`;
}

export interface DialProps {
  /** Current value in display units; null while unavailable. */
  value: number | null;
  min: number;
  max: number;
  /** Recent range, drawn as the highlighted band. */
  rangeLow?: number | null;
  rangeHigh?: number | null;
  /** Numeral shown in the centre while the value is unavailable. */
  display: string;
  /** Formats the animated value for the centre numeral, so it counts with the knob. */
  formatValue?: (value: number) => string;
  /** "°" sits inline at full size; anything else renders as a smaller suffix. */
  unit: string;
  caption?: string;
  label: string;
  className?: string;
}

export function Dial({
  value,
  min,
  max,
  rangeLow,
  rangeHigh,
  display,
  formatValue,
  unit,
  caption,
  label,
  className,
}: DialProps) {
  // useId() contains colons, which break `url(#…)` references.
  const id = useId().replace(/:/g, "");
  const gradientId = `${id}-gradient`;
  const shadowId = `${id}-shadow`;

  const span = max - min || 1;
  const toFraction = (input: number) => clamp01((input - min) / span);
  const toAngle = (fraction: number) => START_ANGLE + fraction * SWEEP;

  const targetFraction = value === null ? null : toFraction(value);
  const hasRange =
    rangeLow !== null && rangeLow !== undefined && rangeHigh !== null && rangeHigh !== undefined;
  const targetRangeFrom = hasRange ? toFraction(rangeLow) : 0;
  const targetRangeTo = hasRange ? toFraction(rangeHigh) : 0;

  const animatedFraction = useAnimatedNumber(targetFraction ?? 0, DIAL_SPRING);
  const animatedValue = useAnimatedNumber(value ?? min, {
    ...DIAL_SPRING,
    from: min,
    precision: span / 2000,
  });
  const rangeFrom = useAnimatedNumber(targetRangeFrom, DIAL_SPRING);
  const animatedRangeTo = useAnimatedNumber(targetRangeTo, DIAL_SPRING);
  // Keep a sliver visible when the range has not moved yet.
  const rangeTo = Math.max(animatedRangeTo, Math.min(1, rangeFrom + 0.012));

  const fraction = targetFraction === null ? null : clamp01(animatedFraction);
  const knob = fraction === null ? null : point(OUTER_RADIUS, toAngle(fraction));
  const numeralColor = fraction === null ? "var(--color-text-tertiary)" : dialColor(fraction);
  const numeral = value !== null && formatValue ? formatValue(animatedValue) : display;
  const hot = targetFraction !== null && targetFraction >= HOT_FRACTION;

  return (
    <svg
      viewBox="0 0 200 200"
      role="img"
      aria-label={`${label}: ${value !== null && formatValue ? formatValue(value) : display}${unit === "°" ? "°" : ` ${unit}`}`}
      className={cn("block aspect-square w-full", className)}
    >
      <defs>
        <linearGradient
          id={gradientId}
          gradientUnits="userSpaceOnUse"
          x1="16"
          y1="100"
          x2="184"
          y2="100"
        >
          <stop offset="0" style={{ stopColor: "var(--dial-cool)" }} />
          <stop offset="0.5" style={{ stopColor: "var(--dial-mid)" }} />
          <stop offset="1" style={{ stopColor: "var(--dial-hot)" }} />
        </linearGradient>
        <filter id={shadowId} x="-60%" y="-60%" width="220%" height="220%">
          <feDropShadow dx="0" dy="1.5" stdDeviation="2" floodOpacity="0.28" />
        </filter>
      </defs>

      {/* Inner band, recent range, and ticks */}
      <circle
        cx="100"
        cy="100"
        r={BAND_RADIUS}
        fill="none"
        strokeWidth={BAND_WIDTH}
        style={{ stroke: "var(--fg-5)" }}
      />
      {hasRange ? (
        <path
          d={arc(BAND_RADIUS, toAngle(rangeFrom), toAngle(rangeTo))}
          fill="none"
          strokeWidth={BAND_WIDTH}
          style={{ stroke: "var(--dial-band)" }}
        />
      ) : null}
      {Array.from({ length: TICKS + 1 }, (_, index) => {
        const tick = index / TICKS;
        const angle = toAngle(tick);
        const [x1, y1] = point(BAND_RADIUS - 3.5, angle);
        const [x2, y2] = point(BAND_RADIUS + 3.5, angle);
        const inRange = hasRange && tick >= rangeFrom - 0.001 && tick <= rangeTo + 0.001;
        return (
          <line
            key={index}
            x1={x1}
            y1={y1}
            x2={x2}
            y2={y2}
            strokeWidth={index % 6 === 0 ? 1.4 : 0.9}
            strokeLinecap="round"
            style={{
              stroke: inRange ? "var(--dial-hot)" : "var(--fg-20)",
              opacity: inRange ? 0.7 : 1,
            }}
          />
        );
      })}

      {/* Outer track and gradient value arc */}
      <path
        d={arc(OUTER_RADIUS, START_ANGLE, START_ANGLE + SWEEP)}
        fill="none"
        strokeWidth={OUTER_WIDTH}
        strokeLinecap="round"
        style={{ stroke: "var(--fg-10)" }}
      />
      {fraction !== null && fraction > 0.004 ? (
        <path
          d={arc(OUTER_RADIUS, START_ANGLE, toAngle(fraction))}
          fill="none"
          strokeWidth={OUTER_WIDTH}
          strokeLinecap="round"
          stroke={`url(#${gradientId})`}
        />
      ) : null}
      {knob && hot ? (
        <circle
          cx={knob[0]}
          cy={knob[1]}
          r="15"
          className="dial-halo"
          style={{ fill: "var(--dial-hot)" }}
        />
      ) : null}
      {knob ? (
        <circle
          cx={knob[0]}
          cy={knob[1]}
          r="9"
          filter={`url(#${shadowId})`}
          style={{ fill: "var(--dial-knob)" }}
        />
      ) : null}

      {/* Centre readout */}
      <text
        x="100"
        y={caption ? 96 : 102}
        textAnchor="middle"
        dominantBaseline="central"
        className="tabular-nums"
        style={{ fill: numeralColor, fontSize: 46, fontWeight: 300, letterSpacing: "-0.02em" }}
      >
        {numeral}
        {unit === "°" ? (
          unit
        ) : (
          <tspan dx="3" style={{ fontSize: 18, fontWeight: 400 }}>
            {unit}
          </tspan>
        )}
      </text>
      {caption ? (
        <text
          x="100"
          y="130"
          textAnchor="middle"
          dominantBaseline="central"
          style={{
            fill: "var(--color-text-tertiary)",
            fontSize: 10,
            fontWeight: 500,
            letterSpacing: "0.08em",
          }}
        >
          {caption}
        </text>
      ) : null}
    </svg>
  );
}
