/**
 * Small animated wrappers: a content swap for state labels and a fan glyph
 * that spins up and down with the real fan speed.
 */

import { useEffect, useRef, useState, type ReactNode } from "react";
import { Fan } from "lucide-react";
import { cn } from "@glaze/core/utils";

import { canAnimate, useMountMotion } from "../lib/motion";

function SwapItem({
  animate,
  className,
  children,
}: {
  animate: boolean;
  className?: string;
  children: ReactNode;
}) {
  const play = useMountMotion() && animate;
  return (
    <span className={cn("inline-flex min-w-0", play && "motion-swap", className)}>{children}</span>
  );
}

/**
 * Cross-fades its content whenever `token` changes, like SwiftUI's
 * `.contentTransition(.opacity)` with a slight scale. The first render is static.
 */
export function Swap({
  token,
  className,
  children,
}: {
  token: string;
  className?: string;
  children: ReactNode;
}) {
  const [previous, setPrevious] = useState(token);
  const [changed, setChanged] = useState(false);
  if (token !== previous) {
    setPrevious(token);
    setChanged(true);
  }

  return (
    <SwapItem key={token} animate={changed} className={className}>
      {children}
    </SwapItem>
  );
}

/**
 * Fan glyph whose rotation follows the fan: faster as it approaches max rpm,
 * easing to a stop when it switches off.
 */
export function SpinningFan({
  ratio,
  className,
  iconClassName = "size-4",
}: {
  ratio: number;
  className?: string;
  iconClassName?: string;
}) {
  const iconRef = useRef<HTMLSpanElement>(null);
  // Revolutions per second, deliberately far below the real fan so it never strobes.
  const targetSpeed = ratio <= 0 ? 0 : 0.35 + 1.4 * Math.min(1, ratio);
  const targetRef = useRef(targetSpeed);
  const motion = useRef({ angle: 0, speed: 0, frame: 0, running: false });

  useEffect(() => {
    targetRef.current = targetSpeed;
    const state = motion.current;
    if (state.running || !canAnimate()) return;
    if (targetSpeed === 0 && state.speed === 0) return;

    state.running = true;
    let last = performance.now();
    const step = (now: number) => {
      const dt = Math.min(0.1, (now - last) / 1000);
      last = now;
      // Spin-up/down inertia with a ~0.7s time constant.
      state.speed += (targetRef.current - state.speed) * (1 - Math.exp(-dt / 0.7));
      if (targetRef.current === 0 && state.speed < 0.02) state.speed = 0;
      state.angle = (state.angle + state.speed * 360 * dt) % 360;
      if (iconRef.current) iconRef.current.style.transform = `rotate(${state.angle.toFixed(2)}deg)`;

      if (state.speed === 0 || !canAnimate()) {
        state.running = false;
        return;
      }
      state.frame = requestAnimationFrame(step);
    };
    state.frame = requestAnimationFrame(step);
  }, [targetSpeed]);

  useEffect(
    () => () => {
      cancelAnimationFrame(motion.current.frame);
      motion.current.running = false;
    },
    [],
  );

  return (
    <span ref={iconRef} aria-hidden className={cn("inline-flex shrink-0", className)}>
      <Fan className={iconClassName} />
    </span>
  );
}
