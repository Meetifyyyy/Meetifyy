/**
 * The background's edge on each slide: how far down it runs (% of the height)
 * at seven points across. On a phone it passes under the words; on a wide
 * screen it passes beside them and rises behind the cards. On the last slide
 * it is the ground the friends stand on.
 */
const NARROW = [
  [39, 33, 29, 27, 27, 29, 35],
  [46, 43, 37, 31, 30, 30, 33],
  [37, 27, 21, 19, 20, 24, 36],
  [29, 29, 31, 34, 39, 44, 47],
  [80, 78, 76, 75, 76, 78, 80],
];
const WIDE = [
  [78, 74, 50, 14, 4, 8, 44],
  [66, 72, 66, 26, 5, 18, 72],
  [90, 82, 46, 16, 12, 4, 14],
  [72, 78, 68, 30, 10, 3, 6],
  [74, 78, 80, 79, 76, 75, 78],
];

/** The shape at `p` slides in, as a path in a 100 by 100 box. */
export function hillsPath(p, wide) {
  const shapes = wide ? WIDE : NARROW;
  const from = Math.min(Math.max(Math.floor(p), 0), shapes.length - 1);
  const to = shapes[Math.min(from + 1, shapes.length - 1)];
  const y = shapes[from].map((v, i) => v + (to[i] - v) * Math.min(Math.max(p - from, 0), 1));
  const step = 100 / (y.length - 1);
  const at = (i) => y[Math.min(Math.max(i, 0), y.length - 1)];
  let d = `M0 101V${y[0].toFixed(2)}`;
  for (let i = 0; i < y.length - 1; i += 1) {
    const x = i * step;
    const c1 = at(i) + (at(i + 1) - at(i - 1)) / 6;
    const c2 = at(i + 1) - (at(i + 2) - at(i)) / 6;
    d += `C${(x + step / 3).toFixed(2)} ${c1.toFixed(2)} ${(x + (2 * step) / 3).toFixed(2)} ${c2.toFixed(2)} ${(x + step).toFixed(2)} ${at(i + 1).toFixed(2)}`;
  }
  return `${d}V101Z`;
}

/** A sun with a rim of sixteen round petals, in a 200 by 200 box. */
export const SUN_PATH = `M190 100${Array.from({ length: 16 }, (_, i) => {
  const at = (r, petals) => {
    const angle = (petals * Math.PI) / 8;
    return `${(100 + r * Math.cos(angle)).toFixed(1)} ${(100 + r * Math.sin(angle)).toFixed(1)}`;
  };
  return `Q${at(105.7, i + 0.5)} ${at(90, i + 1)}`;
}).join('')}Z`;
