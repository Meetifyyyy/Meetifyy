import { describe, it, expect } from 'vitest';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

/**
 * The composer's look while it expands and collapses. Each rule below is a
 * regression seen on the phone (2026-11-18), fixed in PostComposer.module.css:
 *
 *  - the top sheen stretched with the card's height (a % stop), so the top of
 *    the box changed shade at the start of every expand;
 *  - the card's own hairline was cut by the sliding clip (useExpandFlip), so
 *    its bottom edge vanished mid-animation and flashed back at the end, most
 *    visibly in dark mode, where that line is the card's only edge.
 */
const css = readFileSync(fileURLToPath(new URL('../PostComposer.module.css', import.meta.url)), 'utf8');

/** The declarations of the first rule whose selector line is exactly `selector {`. */
function ruleBody(selector) {
  const start = css.indexOf(`${selector} {`);
  if (start < 0) throw new Error(`rule not found: ${selector}`);
  return css.slice(start, css.indexOf('}', start));
}

describe('the composer card surface', () => {
  it('fades its top sheen over fixed pixels, never a percentage of the card height', () => {
    for (const sel of ['.postComposer', ":global(html[data-theme='dark']) .postComposer"]) {
      const body = ruleBody(sel);
      const gradient = /linear-gradient\(([^;]*?)\),/s.exec(body)?.[1];
      expect(gradient, sel).toBeTruthy();
      expect(gradient, sel).not.toMatch(/\d%/);
    }
  });

  it("draws the hairline on the layer that travels with the moving edge, not on the card", () => {
    expect(ruleBody('.postComposer')).toMatch(/border:\s*1px solid transparent/);
    expect(ruleBody(":global(html[data-theme='dark']) .postComposer")).toMatch(/border-color:\s*transparent/);
    const shadow = ruleBody('.composerShadow');
    expect(shadow).toMatch(/border:\s*1px solid rgba/);
    // Above the card's window, or the card's background hides the line.
    expect(Number(/z-index:\s*(\d+)/.exec(shadow)?.[1])).toBeGreaterThan(0);
    expect(ruleBody("[data-theme='dark'] .composerShadow")).toMatch(/border-color:\s*rgba\(255, 255, 255/);
  });
});
