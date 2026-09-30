/**
 * Editable fan curve: five draggable points mapping temperature to a share of
 * each fan's speed range, with a live marker at the temperature being followed.
 * Points are also keyboard adjustable (↑↓ speed, ←→ temperature).
 */

import {
  useId,
  useLayoutEffect,
  useRef,
  useState,
  type KeyboardEvent,
  type PointerEvent,
} from "react";

import {
  curvePercent,
  dialColor,
  FAN_CURVE_MIN_GAP,
  FAN_CURVE_RANGE,
  formatTemperature,
  sameCurve,
  type FanCurvePoint,
  type TemperatureUnit,
} from "../lib/metrics";
import { useAnimatedNumber } from "../lib/motion";

// The chart keeps a fixed height and matches its container's width in pixels,
// so labels and handles stay true-size however wide the card is.
const DEFAULT_WIDTH = 320;
const HEIGHT = 172;
const PAD = { left: 34, right: 10, top: 10, bottom: 22 };
const PLOT_H = HEIGHT - PAD.top - PAD.bottom;
const TEMP_SPAN = FAN_CURVE_RANGE.max - FAN_CURVE_RANGE.min;
const TEMP_TICKS = [40, 60, 80, 100];
const PERCENT_TICKS = [0, 25, 50, 75, 100];

function clamp(value: number, low: number, high: number): number {
  return Math.min(high, Math.max(low, value));
}

const y = (percent: number) => PAD.top + (1 - percent / 100) * PLOT_H;

/** Moves one point while keeping temperatures ordered and speeds non-decreasing. */
function movePoint(
  curve: FanCurvePoint[],
  index: number,
  temp: number,
  percent: number,
): FanCurvePoint[] {
  const previous = curve[index - 1];
  const next = curve[index + 1];
  const low = previous ? previous.temp + FAN_CURVE_MIN_GAP : FAN_CURVE_RANGE.min;
  const high = next ? next.temp - FAN_CURVE_MIN_GAP : FAN_CURVE_RANGE.max;

  return curve.map((point, position) =>
    position === index
      ? {
          temp: clamp(Math.round(temp), low, high),
          percent: clamp(Math.round(percent), previous?.percent ?? 0, next?.percent ?? 100),
        }
      : point,
  );
}

export function FanCurveEditor({
  curve,
  onCommit,
  liveTemp,
  unit,
}: {
  curve: FanCurvePoint[];
  onCommit: (curve: FanCurvePoint[]) => void;
  /** Temperature being followed, in °C. */
  liveTemp: number | null;
  unit: TemperatureUnit;
}) {
  const id = useId().replace(/:/g, "");
  const svgRef = useRef<SVGSVGElement>(null);
  const [width, setWidth] = useState(DEFAULT_WIDTH);
  const WIDTH = width;
  const PLOT_W = WIDTH - PAD.left - PAD.right;
  const x = (temp: number) => PAD.left + ((temp - FAN_CURVE_RANGE.min) / TEMP_SPAN) * PLOT_W;

  useLayoutEffect(() => {
    const element = svgRef.current;
    if (!element) return;
    const measure = () => {
      const next = Math.round(element.getBoundingClientRect().width);
      if (next > 0) setWidth(next);
    };
    measure();
    const observer = new ResizeObserver(measure);
    observer.observe(element);
    return () => observer.disconnect();
  }, []);
  // Draft while dragging; dropped once the saved curve catches up (or changes elsewhere).
  const [draft, setDraft] = useState<{ curve: FanCurvePoint[]; base: FanCurvePoint[] } | null>(
    null,
  );
  const [active, setActive] = useState<number | null>(null);
  const points = draft && sameCurve(draft.base, curve) ? draft.curve : curve;

  const markerTemp = liveTemp === null ? null : clamp(liveTemp, FAN_CURVE_RANGE.min, FAN_CURVE_RANGE.max);
  const animatedTemp = useAnimatedNumber(markerTemp ?? FAN_CURVE_RANGE.min, {
    duration: 0.6,
    precision: 0.02,
  });
  const markerPercent = curvePercent(points, animatedTemp);

  const update = (index: number, temp: number, percent: number) => {
    setDraft({ curve: movePoint(points, index, temp, percent), base: curve });
  };

  const commit = (next: FanCurvePoint[]) => {
    if (!sameCurve(next, curve)) onCommit(next);
  };

  const pointerToValue = (event: PointerEvent<SVGCircleElement>) => {
    const rect = svgRef.current?.getBoundingClientRect();
    if (!rect || rect.width === 0 || rect.height === 0) return null;
    const vx = ((event.clientX - rect.left) / rect.width) * WIDTH;
    const vy = ((event.clientY - rect.top) / rect.height) * HEIGHT;
    return {
      temp: FAN_CURVE_RANGE.min + ((vx - PAD.left) / PLOT_W) * TEMP_SPAN,
      percent: (1 - (vy - PAD.top) / PLOT_H) * 100,
    };
  };

  const handleKeyDown = (index: number, event: KeyboardEvent<SVGCircleElement>) => {
    const point = points[index];
    const step = event.shiftKey ? 1 : 5;
    const moves: Record<string, [number, number]> = {
      ArrowUp: [0, step],
      ArrowDown: [0, -step],
      ArrowRight: [event.shiftKey ? 5 : 1, 0],
      ArrowLeft: [event.shiftKey ? -5 : -1, 0],
    };
    const move = moves[event.key];
    if (!move) return;
    event.preventDefault();
    const next = movePoint(points, index, point.temp + move[0], point.percent + move[1]);
    setDraft({ curve: next, base: curve });
    commit(next);
  };

  const line = points.map((point) => `${x(point.temp).toFixed(1)} ${y(point.percent).toFixed(1)}`);
  const first = points[0];
  const last = points[points.length - 1];
  const path = `M ${x(FAN_CURVE_RANGE.min)} ${y(first.percent)} L ${line.join(" L ")} L ${x(FAN_CURVE_RANGE.max)} ${y(last.percent)}`;
  const area = `${path} L ${x(FAN_CURVE_RANGE.max)} ${y(0)} L ${x(FAN_CURVE_RANGE.min)} ${y(0)} Z`;

  return (
    <svg
      ref={svgRef}
      viewBox={`0 0 ${WIDTH} ${HEIGHT}`}
      height={HEIGHT}
      className="block w-full touch-none select-none"
      role="group"
      aria-label="Fan curve"
    >
      <defs>
        <linearGradient
          id={`${id}-line`}
          gradientUnits="userSpaceOnUse"
          x1={PAD.left}
          y1="0"
          x2={WIDTH - PAD.right}
          y2="0"
        >
          <stop offset="0" style={{ stopColor: "var(--dial-cool)" }} />
          <stop offset="0.5" style={{ stopColor: "var(--dial-mid)" }} />
          <stop offset="1" style={{ stopColor: "var(--dial-hot)" }} />
        </linearGradient>
        <linearGradient id={`${id}-area`} x1="0" y1="0" x2="0" y2="1">
          <stop offset="0" style={{ stopColor: "var(--dial-mid)", stopOpacity: 0.2 }} />
          <stop offset="1" style={{ stopColor: "var(--dial-cool)", stopOpacity: 0.02 }} />
        </linearGradient>
        <filter id={`${id}-shadow`} x="-60%" y="-60%" width="220%" height="220%">
          <feDropShadow dx="0" dy="1" stdDeviation="1.5" floodOpacity="0.3" />
        </filter>
      </defs>

      {/* Grid */}
      {PERCENT_TICKS.map((percent) => (
        <g key={percent}>
          <line
            x1={PAD.left}
            x2={WIDTH - PAD.right}
            y1={y(percent)}
            y2={y(percent)}
            strokeWidth="1"
            style={{ stroke: percent === 0 ? "var(--fg-20)" : "var(--fg-10)" }}
          />
          {percent % 50 === 0 ? (
            <text
              x={PAD.left - 6}
              y={y(percent)}
              textAnchor="end"
              dominantBaseline="central"
              style={{ fill: "var(--color-text-tertiary)", fontSize: 10 }}
            >
              {percent}%
            </text>
          ) : null}
        </g>
      ))}
      {TEMP_TICKS.map((temp) => (
        <text
          key={temp}
          x={x(temp)}
          y={HEIGHT - 6}
          textAnchor={temp === FAN_CURVE_RANGE.max ? "end" : "middle"}
          style={{ fill: "var(--color-text-tertiary)", fontSize: 10 }}
        >
          {formatTemperature(temp, unit)}
        </text>
      ))}

      {/* Curve */}
      <path d={area} fill={`url(#${id}-area)`} />
      <path
        d={path}
        fill="none"
        strokeWidth="2.5"
        strokeLinejoin="round"
        strokeLinecap="round"
        stroke={`url(#${id}-line)`}
      />

      {/* Live temperature */}
      {markerTemp !== null ? (
        <g aria-hidden>
          <line
            x1={x(animatedTemp)}
            x2={x(animatedTemp)}
            y1={PAD.top}
            y2={y(0)}
            strokeWidth="1"
            strokeDasharray="3 3"
            style={{ stroke: "var(--fg-40)" }}
          />
          <circle
            cx={x(animatedTemp)}
            cy={y(markerPercent)}
            r="4"
            style={{
              fill: dialColor((animatedTemp - FAN_CURVE_RANGE.min) / TEMP_SPAN),
              stroke: "var(--dial-knob)",
              strokeWidth: 1.5,
            }}
          />
        </g>
      ) : null}

      {/* Handles */}
      {points.map((point, index) => (
        <circle
          key={index}
          cx={x(point.temp)}
          cy={y(point.percent)}
          r="6.5"
          tabIndex={0}
          role="slider"
          aria-label={`Point ${index + 1}: ${formatTemperature(point.temp, unit)}`}
          aria-valuemin={0}
          aria-valuemax={100}
          aria-valuenow={point.percent}
          aria-valuetext={`${point.percent}% at ${formatTemperature(point.temp, unit)}`}
          data-active={active === index}
          className="curve-point"
          filter={`url(#${id}-shadow)`}
          style={{ fill: "var(--dial-knob)" }}
          onPointerDown={(event) => {
            event.currentTarget.setPointerCapture(event.pointerId);
            setActive(index);
          }}
          onPointerMove={(event) => {
            if (active !== index) return;
            const value = pointerToValue(event);
            if (value) update(index, value.temp, value.percent);
          }}
          onPointerUp={() => {
            setActive(null);
            commit(points);
          }}
          onPointerCancel={() => setActive(null)}
          onKeyDown={(event) => handleKeyDown(index, event)}
        />
      ))}
    </svg>
  );
}
