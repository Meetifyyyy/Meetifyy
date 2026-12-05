import { Fragment, memo, useCallback, useEffect, useLayoutEffect, useRef, useState } from 'react';
import { ChevronLeft } from '@shared/components/icons';
import { useFocusTrap } from '@features/instant-match/hooks/useFocusTrap';
import { usersApi } from '@shared/api/apiClient';
import { useScrollLock } from '@shared/hooks/useScrollLock';
import { hillsPath, SUN_PATH } from './hills';
import { SLIDES } from './slides';
import { useSlider } from './useSlider';
import styles from './Introduction.module.css';

const LAST = SLIDES.length - 1;

export const FIRST_PICTURES = [SLIDES[0]?.crowd, SLIDES[0]?.edge, SLIDES[1]?.edge].filter(Boolean);

/** The words beside the preview, as in the stylesheet. */
const SIDE_BY_SIDE = '(min-width: 600px) and (orientation: landscape), (min-width: 900px)';

/** Each word rises into place a little after the one before it. */
const Words = ({ text, page }) => text.split(' ').map((word, i) => (
  <Fragment key={word}>
    {i > 0 && ' '}
    <span className={styles.word} style={{ '--i': i }} data-page={page}>{word}</span>
  </Fragment>
));

/**
 * A slide's preview, as large as the room there is for it. Drawn once: a slide
 * changing hands in the middle of a swipe must not draw posts again.
 */
const Scene = memo(function Scene({ page }) {
  const ref = useRef(null);
  useLayoutEffect(() => {
    if (typeof ResizeObserver === 'undefined') return undefined;
    const scene = ref.current;
    const stage = scene.parentElement;
    const fit = () => {
      const scale = Math.min(stage.clientWidth / scene.offsetWidth, stage.clientHeight / scene.offsetHeight, 1.35);
      scene.style.scale = scale.toFixed(3);
    };
    fit();
    const observer = new ResizeObserver(fit);
    observer.observe(stage);
    observer.observe(scene);
    return () => observer.disconnect();
  }, []);

  const { Preview, Aside, crowd } = SLIDES[page];
  return (
    <div ref={ref} className={styles.scene}>
      {crowd && <img className={styles.crowd} data-page={page} src={crowd} alt="" />}
      {Aside && <div className={styles.aside} data-page={page}><Aside /></div>}
      <div className={crowd ? styles.preview : styles.welcome} data-page={page}>
        <Preview page={page} />
      </div>
    </div>
  );
});

/** The slides whose previews exist: the first one at once, the rest one by one while nothing else happens. */
function useBuiltSlides(first) {
  const [built, setBuilt] = useState(() => new Set([first]));
  useEffect(() => {
    const next = SLIDES.map((_, i) => i)
      .filter((i) => !built.has(i))
      .sort((a, b) => Math.abs(a - first) - Math.abs(b - first))[0];
    if (next === undefined) return undefined;
    const timer = setTimeout(() => setBuilt(new Set(built).add(next)), 60);
    return () => clearTimeout(timer);
  }, [built, first]);
  return built;
}

/**
 * The product introduction: five slides to swipe or step through. A dialog on a
 * desktop, the whole screen on a phone. There is no way to close it; the last
 * slide's button finishes it, and only once the server has recorded that.
 */
export default function Introduction({ version, initialStep, onFinish }) {
  const [step, setStep] = useState(() => Math.min(Math.max(initialStep, 0), LAST));
  const [firstStep] = useState(step);
  const built = useBuiltSlides(firstStep);
  const [finishing, setFinishing] = useState(false);
  const [failed, setFailed] = useState(false);
  const dialogRef = useRef(null);
  const titleRef = useRef(null);
  const hillsRef = useRef(null);
  const shownStep = useRef(step);
  useScrollLock(true);
  useFocusTrap(dialogRef, true);

  const onStep = (next) => {
    setStep(next);
    setFailed(false);
    // Where to resume. Losing one costs a slide, so nothing waits for it.
    usersApi.saveIntroductionStep(version, next).catch(() => {});
  };
  const [sideBySide] = useState(() => window.matchMedia?.(SIDE_BY_SIDE));
  const drawHills = useCallback((p) => {
    hillsRef.current.setAttribute('d', hillsPath(p, Boolean(sideBySide?.matches)));
  }, [sideBySide]);
  const { slideTo, strip } = useSlider({ rootRef: dialogRef, last: LAST, step, onStep, onDraw: drawHills });

  const go = (next) => {
    onStep(next);
    slideTo(next);
  };

  useEffect(() => {
    if (shownStep.current === step) return;
    shownStep.current = step;
    titleRef.current?.focus({ preventScroll: true });
  }, [step]);

  const finish = async () => {
    setFinishing(true);
    setFailed(false);
    try {
      await onFinish();
    } catch {
      setFinishing(false);
      setFailed(true);
    }
  };

  return (
    <div
      ref={dialogRef}
      className={styles.dialog}
      tabIndex={-1}
      role="dialog"
      aria-modal="true"
      aria-labelledby="introduction-title"
    >
      <div className={styles.sun} data-page={LAST}>
        <svg viewBox="0 0 200 200" aria-hidden="true"><path d={SUN_PATH} /><path d={SUN_PATH} /></svg>
      </div>
      <svg className={styles.hills} viewBox="0 0 100 100" preserveAspectRatio="none" aria-hidden="true">
        <path ref={hillsRef} />
      </svg>

      {SLIDES.map(({ title, text, Picture = Scene }, i) => {
        const current = i === step;
        return (
          <section
            key={title}
            className={styles.slide}
            data-page={i}
            data-current={current || undefined}
            aria-hidden={current ? undefined : true}
          >
            <div className={styles.copy} data-page={i}>
              <h1
                id={current ? 'introduction-title' : undefined}
                ref={current ? titleRef : undefined}
                tabIndex={-1}
                className={styles.title}
              >
                <Words text={title} page={i} />
              </h1>
              {text && <p className={`${styles.text} ${styles.word}`} style={{ '--i': 4 }} data-page={i}>{text}</p>}
            </div>
            <div className={styles.stage} inert="" aria-hidden="true">
              {built.has(i) && <Picture page={i} />}
            </div>
          </section>
        );
      })}
      {SLIDES.map(({ title, edge }, i) => (
        <img key={title} className={styles.edge} data-page={i} src={edge} alt="" />
      ))}

      <div {...strip} className={styles.strip} data-locked={finishing || undefined} tabIndex={-1} aria-hidden="true">
        {SLIDES.map((s) => <div key={s.title} />)}
      </div>

      <div className={styles.controls}>
        {failed && <p className={styles.error} role="alert">That didn’t go through. Please try again.</p>}
        <div className={styles.row}>
          <button
            type="button"
            className={styles.back}
            aria-label="Back"
            data-hidden={step === 0 || undefined}
            onClick={() => go(step - 1)}
            disabled={finishing || step === 0}
          >
            <ChevronLeft size={22} />
          </button>
          <button
            type="button"
            className={styles.next}
            aria-label={step < LAST ? 'Next' : 'Let’s get started.'}
            data-last={step === LAST || undefined}
            onClick={step < LAST ? () => go(step + 1) : finish}
            disabled={finishing}
          >
            <span>Next</span>
            <span>Let’s get started.</span>
          </button>
        </div>
      </div>
    </div>
  );
}
