/**
 * Motion primitives. Springs follow SwiftUI's duration/bounce model and are
 * interruptible (they keep their velocity when retargeted). Everything snaps
 * straight to its target under Reduce Motion or while the window is hidden, so
 * nothing is ever left mid-animation in a background window.
 */

import { useLayoutEffect, useRef, useState } from "react";

export interface SpringOptions {
  /** Perceptual duration in seconds, as in SwiftUI's `.spring(duration:bounce:)`. */
  duration?: number;
  /** 0 = no overshoot. Keep small (≤ 0.2) for UI. */
  bounce?: number;
  /** Settle threshold, in the animated value's own units. */
  precision?: number;
  /** Value to animate from on mount; omit to start at the target. */
  from?: number;
}

const reducedMotion =
  typeof window === "undefined" ? null : window.matchMedia("(prefers-reduced-motion: reduce)");

export function prefersReducedMotion(): boolean {
  return reducedMotion?.matches ?? false;
}

/** True when animations can actually be seen and should play. */
export function canAnimate(): boolean {
  return !prefersReducedMotion() && document.visibilityState === "visible";
}

interface SpringState {
  value: number;
  velocity: number;
  frame: number;
  timer: ReturnType<typeof setTimeout> | undefined;
}

/**
 * Drives `apply` with a spring toward `target`. `apply` writes straight to the
 * DOM (or state), so animated properties must not also be set in JSX.
 */
export function useSpring(
  target: number,
  apply: (value: number) => void,
  { duration = 0.5, bounce = 0, precision = 0.001, from }: SpringOptions = {},
): void {
  const applyRef = useRef(apply);
  const state = useRef<SpringState | null>(null);

  useLayoutEffect(() => {
    applyRef.current = apply;
  });

  useLayoutEffect(() => {
    const spring = (state.current ??= {
      value: from ?? target,
      velocity: 0,
      frame: 0,
      timer: undefined,
    });

    cancelAnimationFrame(spring.frame);
    clearTimeout(spring.timer);

    const settle = () => {
      cancelAnimationFrame(spring.frame);
      clearTimeout(spring.timer);
      spring.value = target;
      spring.velocity = 0;
      applyRef.current(target);
    };

    if (!canAnimate() || !Number.isFinite(spring.value)) {
      settle();
      return;
    }

    applyRef.current(spring.value);
    if (Math.abs(spring.value - target) < precision && Math.abs(spring.velocity) < precision) {
      settle();
      return;
    }

    const stiffness = ((2 * Math.PI) / duration) ** 2;
    const damping = (4 * Math.PI * (1 - bounce)) / duration;
    let last = performance.now();

    const step = (now: number) => {
      // Sub-step so long frames stay stable.
      let remaining = Math.min(0.1, (now - last) / 1000);
      last = now;
      while (remaining > 0) {
        const dt = Math.min(remaining, 1 / 120);
        const force = -stiffness * (spring.value - target) - damping * spring.velocity;
        spring.velocity += force * dt;
        spring.value += spring.velocity * dt;
        remaining -= dt;
      }

      if (Math.abs(spring.value - target) < precision && Math.abs(spring.velocity) < precision) {
        settle();
        return;
      }
      applyRef.current(spring.value);
      spring.frame = requestAnimationFrame(step);
    };

    spring.frame = requestAnimationFrame(step);
    // WebKit can stop delivering frames to occluded windows; land on the target anyway.
    spring.timer = setTimeout(settle, duration * 2000 + 150);
    // `from` only matters on mount, so it is deliberately not a dependency.
  }, [target, duration, bounce, precision]);

  useLayoutEffect(
    () => () => {
      if (!state.current) return;
      cancelAnimationFrame(state.current.frame);
      clearTimeout(state.current.timer);
    },
    [],
  );
}

/** A spring-animated number for values rendered through React (e.g. SVG geometry). */
export function useAnimatedNumber(target: number, options?: SpringOptions): number {
  const [value, setValue] = useState(options?.from ?? target);
  useSpring(target, setValue, options);
  return value;
}

/** Whether a just-mounted element should play its entrance (fixed at mount). */
export function useMountMotion(): boolean {
  const [play] = useState(canAnimate);
  return play;
}
