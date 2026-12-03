import { flushSync } from 'react-dom';

let current = null;

/**
 * Changes what the chat list shows (inbox or Requests) with the app's page
 * slide. The browser moves pictures of the list before and after, so nothing is
 * rendered while it runs; only the list is captured (`data-slide-list` in
 * global.css). Without support, or with reduced motion, it just changes.
 *
 * @param {'open'|'close'} direction
 * @param {() => void} change
 */
export function slideList(direction, change) {
  const root = document.documentElement;
  if (!document.startViewTransition || window.matchMedia('(prefers-reduced-motion: reduce)').matches) {
    change();
    return;
  }
  root.dataset.listSlide = direction;
  const run = document.startViewTransition(() => flushSync(change));
  current = run;
  const done = () => {
    // A second tap may have started the next slide already.
    if (current !== run) return;
    current = null;
    delete root.dataset.listSlide;
  };
  run.ready.catch(() => {}); // skipped by that second tap
  run.finished.then(done, done);
}
