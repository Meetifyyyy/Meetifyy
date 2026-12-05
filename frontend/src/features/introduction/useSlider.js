import { useCallback, useEffect, useLayoutEffect, useRef } from 'react';

const reducedMotion = () => Boolean(window.matchMedia?.('(prefers-reduced-motion: reduce)').matches);

/** Beyond this many slides away an element is out of sight, and is left alone. */
const OUT_OF_SIGHT = 1.25;

/**
 * Swiping between slides. An empty strip of pages (`stripRef`) does the
 * scrolling, so touch and trackpads keep the browser's own momentum, and
 * everything drawn follows it: each `data-page` element in `rootRef` is told
 * how many pages away it is (`--d`).
 *
 * A frame reads one scroll position and writes only to the elements in sight:
 * nothing in it asks the page for its layout.
 */
export function useSlider({ rootRef, last, step, onStep, onDraw }) {
  const stripRef = useRef(null);
  const stepRef = useRef(step);
  /** The page a button or a mouse drag is on its way to. */
  const target = useRef(null);
  stepRef.current = step;

  const width = useRef(0);
  /** The elements that move. Looked up again after each render. */
  const moving = useRef(null);

  const draw = useCallback(() => {
    const p = width.current ? stripRef.current.scrollLeft / width.current : stepRef.current;
    moving.current ??= Array.from(rootRef.current.querySelectorAll('[data-page]'), (el) => ({
      el, page: Number(el.dataset.page), shown: null,
    }));
    moving.current.forEach((item) => {
      const d = item.page - p;
      const shown = Math.abs(d) < OUT_OF_SIGHT;
      if (shown) item.el.style.setProperty('--d', d.toFixed(4));
      if (shown !== item.shown) item.el.style.visibility = shown ? '' : 'hidden';
      item.shown = shown;
    });
    onDraw(p);
    return p;
  }, [rootRef, onDraw]);

  const slideTo = useCallback((page) => {
    const strip = stripRef.current;
    target.current = page;
    strip.scrollTo?.({ left: page * strip.clientWidth, behavior: reducedMotion() ? 'instant' : 'smooth' });
  }, []);

  const onScroll = () => {
    const p = draw();
    const page = Math.round(p);
    if (target.current !== null) {
      if (page !== target.current || Math.abs(p - page) > 0.01) return;
      target.current = null;
      stripRef.current.style.scrollSnapType = '';
    }
    if (page !== stepRef.current) onStep(page);
  };

  // Starts on the saved slide, and stays on its slide when the size changes.
  useLayoutEffect(() => {
    const place = () => {
      const strip = stripRef.current;
      width.current = strip.clientWidth;
      strip.scrollLeft = stepRef.current * width.current;
      draw();
    };
    place();
    window.addEventListener('resize', place);
    return () => window.removeEventListener('resize', place);
  }, [draw]);

  // What is drawn may have changed.
  useLayoutEffect(() => {
    moving.current = null;
    draw();
  });

  // A mouse drags the strip; touch and trackpads scroll it by themselves.
  const drag = useRef(null);
  const onPointerDown = (e) => {
    target.current = null;
    if (e.pointerType !== 'mouse' || e.button !== 0) return;
    e.currentTarget.setPointerCapture(e.pointerId);
    e.currentTarget.style.scrollSnapType = 'none';
    drag.current = { x: e.clientX, left: e.currentTarget.scrollLeft, page: stepRef.current };
  };
  const onPointerMove = (e) => {
    if (drag.current) e.currentTarget.scrollLeft = drag.current.left - (e.clientX - drag.current.x);
  };
  const onPointerUp = (e) => {
    if (!drag.current) return;
    const { x, page } = drag.current;
    drag.current = null;
    const moved = x - e.clientX;
    const next = Math.abs(moved) < 50 ? page : page + Math.sign(moved);
    const to = Math.min(Math.max(next, 0), last);
    slideTo(to);
    if (to !== stepRef.current) onStep(to);
    onScroll();
  };

  // The browser's own gestures take over from a button's slide.
  useEffect(() => {
    const strip = stripRef.current;
    const release = () => { target.current = null; strip.style.scrollSnapType = ''; };
    strip.addEventListener('wheel', release, { passive: true });
    return () => strip.removeEventListener('wheel', release);
  }, []);

  return {
    slideTo,
    strip: { ref: stripRef, onScroll, onPointerDown, onPointerMove, onPointerUp, onPointerCancel: onPointerUp },
  };
}
