/**
 * The page the build wrote into the HTML (scripts/prerender-pages.mjs), shown
 * to signed-out visitors until the app has drawn the same page in #root.
 */
const pageEl = () => document.getElementById('static-page');

export const hasStaticPage = () => typeof document !== 'undefined' && Boolean(pageEl());

/** Swaps the static page for the app's, at the same scroll position. */
export function dropStaticPage() {
  const page = pageEl();
  if (!page) return;
  const y = window.scrollY;
  const times = page.getAnimations?.({ subtree: true }).map((a) => a.currentTime) ?? [];
  page.remove();
  document.getElementById('static-page-style')?.remove();
  window.scrollTo({ top: y, behavior: 'instant' });
  // The moving strip carries on from where it was.
  const now = document.getElementById('root')?.getAnimations?.({ subtree: true }) ?? [];
  if (now.length === times.length) now.forEach((a, i) => { a.currentTime = times[i]; });
}

/** The same, once the pictures already on screen can be drawn again. */
export function replaceStaticPage() {
  if (!hasStaticPage()) return;
  const drawn = new Set([...pageEl().querySelectorAll('img')].filter((img) => img.complete).map((img) => img.src));
  const pictures = [...document.querySelectorAll('#root img:not([loading="lazy"])')].filter((img) => drawn.has(img.src));
  const ready = Promise.all(pictures.map((img) => img.decode?.().catch(() => {})));
  Promise.race([ready, new Promise((done) => { setTimeout(done, 1000); })]).then(dropStaticPage);
}
