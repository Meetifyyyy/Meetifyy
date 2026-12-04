/** @vitest-environment jsdom */
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { act, render } from '@testing-library/react';
import { ThemeProvider, useTheme } from '../ThemeContext';
import { setThemeTransitionDriver } from '@shared/theme/themeTransition';

let ctx;
const Probe = () => { ctx = useTheme(); return null; };

let calls;

beforeEach(() => {
  calls = [];
  window.matchMedia = vi.fn(() => ({ matches: false, addEventListener() {}, removeEventListener() {} }));
  document.documentElement.setAttribute('data-theme', 'light');
  // Records what was asked for and applies at once.
  setThemeTransitionDriver({ switchTo: (theme, { apply }) => { calls.push(theme); apply(theme); } });
  render(<ThemeProvider><Probe /></ThemeProvider>);
});

afterEach(() => {
  vi.restoreAllMocks();
  setThemeTransitionDriver(null);
  document.documentElement.removeAttribute('data-theme');
});

describe('toggleTheme', () => {
  it('asks for the other theme each time and records the choice', () => {
    act(() => ctx.toggleTheme());
    act(() => ctx.toggleTheme());
    act(() => ctx.toggleTheme());
    expect(calls).toEqual(['dark', 'light', 'dark']);
    expect(ctx.theme).toBe('dark');
    expect(localStorage.getItem('theme_preference_set')).toBe('true');
  });

  it('changes nothing when the driver ignores the press', () => {
    setThemeTransitionDriver({ switchTo: () => {} });
    act(() => ctx.toggleTheme());
    expect(ctx.theme).toBe('light');
  });
});
