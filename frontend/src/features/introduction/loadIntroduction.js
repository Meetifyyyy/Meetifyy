import { lazy } from 'react';

const load = () => import('./Introduction');

// One visit per account: not in the bundle everyone else loads.
const Lazy = lazy(load);
let loaded = null;

/** The slides: at once if they were preloaded, as soon as they arrive if not. */
export const introductionScreen = () => loaded ?? Lazy;

/** Fetches the slides and the first one's pictures, for a screen that leads to them. */
export async function preloadIntroduction() {
  try {
    const slides = await load();
    loaded = slides.default;
    await Promise.all(slides.FIRST_PICTURES.map((src) => {
      const image = new Image();
      image.src = src;
      return image.decode();
    }));
  } catch {
    // They load when they are shown.
  }
}
