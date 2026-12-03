import { cubicOut } from 'svelte/easing';
import type { TransitionConfig } from 'svelte/transition';

/** True when the OS or the in-app setting asks for reduced motion. */
export function reducedMotion(): boolean {
  if (typeof window === 'undefined') return true;
  return (
    document.documentElement.dataset.reduceMotion === 'on' ||
    window.matchMedia('(prefers-reduced-motion: reduce)').matches
  );
}

/** A damped spring as an easing curve (≈ SwiftUI `.smooth` with a little bounce). */
export function springEase(t: number): number {
  const damping = 7;
  const freq = 11;
  return 1 - Math.exp(-damping * t) * Math.cos(freq * t * (1 - t * 0.2));
}

/** Sheets and popovers: rise and grow a little, with a spring. */
export function pop(_node: Element, { y = 18, scale = 0.96, duration = 420 } = {}): TransitionConfig {
  if (reducedMotion()) return { duration: 120, css: (t) => `opacity:${t}` };
  return {
    duration,
    css: (t) => {
      const s = springEase(t);
      return `opacity:${Math.min(1, t * 2.5)}; transform: translateY(${(1 - s) * y}px) scale(${scale + (1 - scale) * s})`;
    },
  };
}

export function fadeFast(_node: Element, { duration = 180 } = {}): TransitionConfig {
  return { duration: reducedMotion() ? 1 : duration, easing: cubicOut, css: (t) => `opacity:${t}` };
}

/** Content sliding in from a side, for step changes (onboarding, showcase pages). */
export function slide(_node: Element, { x = 40, duration = 420 } = {}): TransitionConfig {
  if (reducedMotion()) return { duration: 150, css: (t) => `opacity:${t}` };
  return {
    duration,
    css: (t) => {
      const s = springEase(t);
      return `opacity:${t}; transform: translateX(${(1 - s) * x}px)`;
    },
  };
}
