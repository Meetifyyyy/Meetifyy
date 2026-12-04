import { memo, useCallback, useEffect, useRef, useState, useSyncExternalStore } from 'react';
import {
  AnimatePresence,
  animate,
  motion,
  useAnimate,
  useIsPresent,
  useMotionValue,
  useReducedMotion,
  useTransform,
} from 'framer-motion';
import Avatar from '../../components/avatar/Avatar';
import CalendarIcon from '../../components/ui/CalendarIcon';
import { DEFAULT_ACTIVITY_COVERS, getDefaultActivityCover } from '../../utils/activityCover';
import {
  bannerDismiss,
  bannerDismissNow,
  bannerFinish,
  bannerHold,
  bannerMarkShown,
  bannerPause,
  bannerRelease,
  bannerResume,
  bannerSnapshot,
  bannerSubscribe,
} from './bannerStore';
import styles from './NotificationBanner.module.css';

/*
 * The single host for instant notifications. A card comes out of the top centre
 * of the screen and grows as it moves down to its place (one row per
 * notification, up to three), and leaves the same way. The shell is never
 * unmounted while it has work, so every change is one continuous shape. The
 * store decides which rows exist (and queues the rest); this file only animates.
 *
 * Smoothness rules this file follows (each fixes something seen on device):
 * - Every banner property is a motion value, and a reset is a synchronous
 *   jump(). Resets used to be zero-length animations, which had not landed
 *   when the real animation started in the same tick, so it started from the
 *   stale value: after a swipe the next notification opened already expanded.
 * - The content grows with the shape: it scales and fades in on the same
 *   spring as the clip, from the same moment, so the banner is never an
 *   empty box waiting for its content.
 * - Rows restack as one block. A new row enters from a full row above the top
 *   edge and moves on the same spring as the rows it pushes down, so there is
 *   never a band between them; the clip grows on that spring too. A leaving
 *   row fades where it is, underneath (z-index 0), and the rows taking its
 *   slot slide over it while the clip's bottom edge follows the last row.
 * - A swipe moves only what is under the finger: the whole banner when it
 *   shows one notification, otherwise just that row. A swiped row lifts out:
 *   the shell's clip opens sideways only (so the row can leave the banner
 *   without being cut at its edge), the banner's own shape stays on the
 *   backdrop and frame, and the other rows stay inside it untouched. Only
 *   the lifted row rounds its corners - one element's border-radius.
 * - While the rows are handled (a finger down, a row lifted, the banner being
 *   flung) the store holds the visible set: nothing new is promoted under the
 *   finger. Waiting notifications enter as soon as the hold lifts.
 * - A released swipe keeps the finger's speed: a spring seeded with the drag
 *   velocity, both for flinging away and for settling back.
 * - Only transform, opacity and the shell's clip animate. The shell never
 *   changes size; it is laid out once at its largest.
 */

// The drop the card grows out of, above the screen's edge.
const START_W = 64;
const START_H = 22;
const ROW_H = 64;
const MAX_W = 380;
const RADIUS = 24;
const MAX_ROWS = 3;
const SHELL_H = ROW_H * MAX_ROWS;

// Rows restacking: critically damped (2 * sqrt(560) ~ 47), no overshoot, so
// the clip's edge and the rows can never part.
const SPRING = { type: 'spring', stiffness: 560, damping: 48, mass: 1, restDelta: 0.5 };
// Moving down and growing share this one spring. restDelta is in the animated
// value's own units: a pixel-sized 0.5 let a 0..1 spring call itself done far
// from its target and snap the rest of the way.
const OPEN = { type: 'spring', stiffness: 170, damping: 22.4, mass: 1, restDelta: 0.0005, restSpeed: 0.005 };
const LEAVE = { duration: 0.26, ease: [0.5, 0, 0.75, 0.4] };
const EASE_OUT = [0.22, 1, 0.36, 1];
const EASE_IN = [0.4, 0, 1, 1];
const REDUCED = { duration: 0.18, ease: EASE_OUT };

// How far ahead of the shape the content is, in scale, as it grows with it.
const CONTENT_FROM = 0.94;

const SWIPE_DISTANCE = 72;
const SWIPE_VELOCITY = 500;

function expandedWidth() {
  if (typeof window === 'undefined') return MAX_W;
  return Math.min(MAX_W, window.innerWidth - 24);
}

/** How far up the card starts: the drop just clear of the screen's edge. */
const aboveScreen = (host) => -((host?.offsetTop || 0) + START_H + 8);

/** The visible shape: a centred w x h rounded rect inside the fixed shell. */
function clipFor(w, h, r) {
  const side = Math.max(0, (expandedWidth() - w) / 2);
  return `inset(0px ${side}px ${SHELL_H - h}px ${side}px round ${r}px)`;
}
/**
 * The shape from its two drivers: `open` (0 = drop, 1 = card; the
 * spring may carry it a little past 1) and the card's height.
 */
function shapeClip(open, cardH, fullW) {
  // The spring's give shows only sideways (where the shell's own edge bounds
  // it): an overshoot in height would open space below the last row.
  const o = Math.min(1, Math.max(0, open));
  const w = START_W + (fullW - START_W) * Math.max(0, open);
  const h = START_H + (cardH - START_H) * o;
  const r = START_H / 2 + (RADIUS - START_H / 2) * o;
  return clipFor(w, h, r);
}
// The border frame is the shell's size plus 1px all round, placed at -1px;
// the same inset numbers then describe a rect 1px larger, one radius up.
const frameClip = (clip) => clip.replace(/round ([-\d.e]+)px/, (_m, r) => `round ${Number(r) + 1}px`);
// While a row is lifted the shell keeps the shape's top and bottom but opens
// sideways, so the row can leave without being cut; the shape itself stays
// on the backdrop and frame.
const INSET_RE = /inset\(\s*(\S+)\s+\S+\s+(\S+)\s+\S+\s+round[^)]*\)/;
const liftClip = (clip) => clip.replace(INSET_RE, (_m, top, bottom) => `inset(${top} -2000px ${bottom} -2000px)`);

function Leading({ content, size }) {
  if (content.variant === 'activity') {
    return (
      <span className={styles.coverWrap} style={{ width: size, height: size }}>
        <img
          src={content.avatar || getDefaultActivityCover(content.title || '')}
          alt=""
          className={styles.cover}
          onError={(e) => {
            e.currentTarget.onerror = null;
            e.currentTarget.src = DEFAULT_ACTIVITY_COVERS[0];
          }}
        />
        {content.activityDate ? (
          <span className={styles.calendarBadge}>
            <CalendarIcon date={content.activityDate} size="badge" style={{ boxShadow: 'none' }} />
          </span>
        ) : null}
      </span>
    );
  }
  return <Avatar src={content.avatar} name={content.title} size={`${size}px`} isGroup={Boolean(content.isGroup)} />;
}

const Row = memo(function Row({
  item, index, last, enterFrom, spring, wasDragged, swipeable, onSwipeStart, onSwipeEnd, onFlingDone, onSettled, track,
}) {
  const { content } = item;
  const [rowRef, animateRow] = useAnimate();
  // Owned, so "back in place" means the value is actually back at 0.
  const x = useMotionValue(0);
  const rowDraggedRef = useRef(false);
  const [lifted, setLifted] = useState(false);
  // A row on its way out keeps rendering until its exit ends; it must not
  // take a tap or a drag meant for the row sliding into its place.
  const isPresent = useIsPresent();
  // Where it first appears is fixed at mount (enterFrom, in rows): inside an
  // banner that is already open, it and any rows arriving with it come down
  // as one block from above the top edge (hidden by the clip, so fully
  // opaque - nothing fades through to an empty banner); in one that is only
  // now opening it is simply there, revealed by the shape growing round it.
  const [initial] = useState(() => ({ opacity: 1, y: enterFrom * ROW_H }));
  // The banner reads where its rows really are (not where they are headed),
  // so its edge can never run ahead of them.
  const y = useMotionValue(initial.y);
  const { key } = item;
  useEffect(() => track(key, y, isPresent), [track, key, y, isPresent]);
  // Moved on the main thread, like the banner's edge, so both are written
  // in the same frame. Through the `animate` prop, framer hands a row's
  // transform to the browser (WAAPI), which starts it frames later: the
  // card grew and the rows followed behind it.
  const targetY = index * ROW_H;
  useEffect(() => {
    if (!isPresent) return undefined;
    const controls = animate(y, targetY, spring);
    return () => controls.stop();
  }, [y, targetY, spring, isPresent]);

  const handleDragEnd = useCallback((_e, info) => {
    const { x: dx } = info.offset;
    const { x: vx } = info.velocity;
    const flung = Math.abs(dx) > SWIPE_DISTANCE || Math.abs(vx) > SWIPE_VELOCITY;
    onSwipeEnd(item.key, flung);
    if (flung) {
      const dir = (Math.abs(vx) > SWIPE_VELOCITY ? vx : dx) > 0 ? 1 : -1;
      animateRow(rowRef.current, { x: dir * (window.innerWidth * 0.6 + expandedWidth()) }, {
        type: 'spring', stiffness: 220, damping: 32, velocity: vx, restDelta: 2,
      });
      animateRow(rowRef.current, { opacity: 0 }, { duration: 0.2, delay: 0.04, ease: EASE_IN })
        .then(() => onFlingDone(item.key));
    } else {
      animate(x, 0, { type: 'spring', stiffness: 500, damping: 40, velocity: vx, restDelta: 0.1, restSpeed: 2 })
        .then(() => {
          setLifted(false);
          onSettled(item.key);
        });
    }
  }, [animateRow, rowRef, x, item.key, onSwipeEnd, onFlingDone, onSettled]);

  const open = useCallback(() => {
    if (rowDraggedRef.current) {
      rowDraggedRef.current = false;
      return;
    }
    if (wasDragged()) return;
    item.onOpen?.();
    bannerDismiss(item.key);
  }, [item, wasDragged]);

  let cls = styles.row;
  if (index > 0) cls += ` ${styles.rowDivided}`;
  if (index === 0) cls += ` ${styles.rowFirst}`;
  if (last) cls += ` ${styles.rowLast}`;
  if (lifted) cls += ` ${styles.rowLifted}`;

  return (
    <motion.div
      ref={rowRef}
      // Placed explicitly at index * ROW_H; no layout projection, which
      // snapped the rows below a new arrival and blanked them for a frame.
      className={cls}
      style={{ x, y, zIndex: 1, pointerEvents: isPresent ? undefined : 'none' }}
      initial={{ opacity: initial.opacity }}
      animate={{ opacity: 1 }}
      // Fade in place, beneath the rows that slide over its slot.
      exit={{
        opacity: 0,
        zIndex: 0,
        // Lasts as long as the restack and stays visible until late in it,
        // so the rows sliding over its slot cover it before it is gone.
        transition: { opacity: { duration: 0.34, ease: EASE_IN }, zIndex: { duration: 0 } },
      }}
      transition={{ opacity: { duration: 0.2, ease: EASE_OUT } }}
      role="button"
      tabIndex={0}
      aria-label={`${content.title}: ${content.body}`}
      drag={swipeable && isPresent ? 'x' : false}
      dragDirectionLock
      dragMomentum={false}
      dragElastic={0.9}
      whileDrag={{ zIndex: 2 }}
      onDragStart={() => {
        rowDraggedRef.current = true;
        setLifted(true);
        onSwipeStart(item.key);
      }}
      onDragEnd={handleDragEnd}
      onPointerDown={() => { rowDraggedRef.current = false; }}
      onClick={open}
      onKeyDown={(e) => {
        if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); open(); }
        if (e.key === 'Escape') bannerDismiss(item.key);
      }}
    >
      <Leading content={content} size={40} />
      <div className={styles.text}>
        <div className={styles.titleRow}>
          <span className={styles.title}>{content.title}</span>
          {item.count > 1 ? <span className={styles.count}>{item.count}</span> : null}
        </div>
        <div key={item.revision} className={styles.body}>
          {content.actor ? <span className={styles.actor}>{content.actor}: </span> : null}
          {content.body}
        </div>
      </div>
    </motion.div>
  );
});

export default function NotificationBanner() {
  const { items, closing } = useSyncExternalStore(bannerSubscribe, bannerSnapshot, bannerSnapshot);
  const reduceMotion = useReducedMotion();
  const phaseRef = useRef('hidden');
  const runRef = useRef(0);
  const hostRef = useRef(null);
  const draggedRef = useRef(false);
  const swipingRef = useRef(false);
  const pressRef = useRef(false);
  const liftedRef = useRef(false);
  const draggingRef = useRef(new Set()); // row keys under a finger
  const flingingRef = useRef(new Set()); // row keys flying off

  // Everything the banner animates. One owner each; resets are jumps.
  // The shape: drop <-> card progress, the card's height on the rows'
  // spring, and the bottom of the lowest row actually on screen. While the
  // card grows, its edge is held to that row, so new space never opens
  // ahead of the content; while it shrinks, the row fading out covers it.
  const openness = useMotionValue(0);
  const cardHeight = useMotionValue(ROW_H);
  const cardTargetRef = useRef(ROW_H);
  const rowsBottom = useMotionValue(0);
  const fullWidth = useMotionValue(expandedWidth());
  const shape = useTransform([openness, cardHeight, rowsBottom, fullWidth], ([o, h, bottom, w]) => {
    const growing = cardTargetRef.current > h + 0.5;
    return shapeClip(o, growing && bottom > 0 ? Math.min(h, bottom) : h, w);
  });
  const rowYs = useRef(new Map()); // key -> { y, present }
  const measureRows = useCallback(() => {
    let bottom = 0;
    rowYs.current.forEach(({ y, present }) => { if (present) bottom = Math.max(bottom, y.get() + ROW_H); });
    rowsBottom.set(bottom);
  }, [rowsBottom]);
  const trackRow = useCallback((key, y, present) => {
    rowYs.current.set(key, { y, present });
    const stop = y.on('change', measureRows);
    measureRows();
    return () => {
      stop();
      rowYs.current.delete(key);
      measureRows();
    };
  }, [measureRows]);
  const lift = useMotionValue(0);
  const shellClip = useTransform([shape, lift], ([s, l]) => (l ? liftClip(s) : s));
  const borderClip = useTransform(shape, frameClip);
  const stageX = useMotionValue(0);
  const stageY = useMotionValue(0);
  const stageOpacity = useMotionValue(0);
  const contentOpacity = useMotionValue(0);
  const contentScale = useMotionValue(CONTENT_FROM);

  const count = items.length;
  // Which rows are showing, not just how many: a queued one swapping in for
  // one that left changes the banner as much as an arrival does.
  const layoutKey = items.map((i) => i.key).join('|');
  const spring = reduceMotion ? REDUCED : SPRING;
  const motionRef = useRef({ spring, reduceMotion });
  motionRef.current = { spring, reduceMotion };

  // Where rows new in this render start. While the content is not visible
  // yet (banner opening or leaving) they are simply
  // placed; once it is, the new ones come down together from above the top.
  // They stack directly above wherever the current top row really is (it
  // may itself still be coming down), so arrivals in quick succession form
  // one block instead of starting on top of each other.
  const prevKeysRef = useRef(new Set());
  const placed = contentOpacity.get() < 0.3;
  const entering = items.filter((i) => !prevKeysRef.current.has(i.key)).length;
  let topY = Infinity;
  rowYs.current.forEach(({ y, present }, key) => {
    if (present && prevKeysRef.current.has(key)) topY = Math.min(topY, y.get());
  });
  if (!Number.isFinite(topY)) topY = 0;
  const enterFrom = (index) => (placed ? index : topY / ROW_H - (entering - index));
  useEffect(() => { prevKeysRef.current = new Set(items.map((i) => i.key)); }, [items]);

  // ---- press: pauses clocks and holds the visible set -------------------
  // Released from the window, so a finger lifted off the banner (or a drag
  // that ends elsewhere) still releases it.
  const pressEnd = useCallback(() => {
    if (!pressRef.current) return;
    pressRef.current = false;
    window.removeEventListener('pointerup', pressEnd, true);
    window.removeEventListener('pointercancel', pressEnd, true);
    bannerResume('press');
    bannerRelease('press');
  }, []);
  const pressStart = useCallback(() => {
    draggedRef.current = false;
    if (pressRef.current) return;
    pressRef.current = true;
    bannerPause('press');
    bannerHold('press');
    window.addEventListener('pointerup', pressEnd, true);
    window.addEventListener('pointercancel', pressEnd, true);
  }, [pressEnd]);
  useEffect(() => () => {
    pressEnd();
    bannerRelease('lift');
    bannerRelease('swipe');
    bannerResume('motion');
  }, [pressEnd]);

  // ---- a row lifted out by a swipe ---------------------------------------
  const endLift = useCallback(() => {
    draggingRef.current.clear();
    flingingRef.current.clear();
    if (!liftedRef.current) return;
    liftedRef.current = false;
    lift.set(0);
    bannerRelease('lift');
  }, [lift]);

  // The clip closes again once no row is held or flying. The rows below a
  // dismissed one are already sliding up under the shape's spring, so
  // nothing has to wait for them.
  const tryUnlift = useCallback(() => {
    if (!liftedRef.current) return;
    if (draggingRef.current.size || flingingRef.current.size) return;
    endLift();
  }, [endLift]);

  const handleRowSwipeStart = useCallback((key) => {
    draggingRef.current.add(key);
    if (liftedRef.current) return;
    liftedRef.current = true;
    bannerHold('lift');
    lift.set(1);
  }, [lift]);
  const handleRowSwipeEnd = useCallback((key, flung) => {
    draggingRef.current.delete(key);
    if (flung) flingingRef.current.add(key);
  }, []);
  const handleRowFlingDone = useCallback((key) => {
    flingingRef.current.delete(key);
    bannerDismissNow(key);
    tryUnlift();
  }, [tryUnlift]);

  // Keep the banner in step with the viewport.
  useEffect(() => {
    const onResize = () => {
      fullWidth.set(expandedWidth());
    };
    window.addEventListener('resize', onResize);
    return () => window.removeEventListener('resize', onResize);
  }, [fullWidth]);

  // Drive the shell to match the store: which rows, and whether it is closing.
  //
  // No row's time may run out while the banner is reshaping: a row expiring
  // halfway through the card growing for a new arrival yanked it out mid-
  // motion. Clocks pause ('motion') for every change and resume when it has
  // settled, each row then keeping at least the store's minimum resume time,
  // so a leave always starts from a still banner.
  useEffect(() => {
    if (swipingRef.current) return;
    const run = ++runRef.current;
    const alive = () => run === runRef.current;
    const { spring: sp, reduceMotion: reduced } = motionRef.current;
    const open = reduced ? REDUCED : OPEN;
    const go = (value, to, transition) => animate(value, to, transition);

    // A row that left while held (dismissed elsewhere) can no longer end its
    // gesture; forget it so the clip can close.
    const keys = new Set(bannerSnapshot().items.map((i) => i.key));
    draggingRef.current.forEach((k) => { if (!keys.has(k)) draggingRef.current.delete(k); });
    flingingRef.current.forEach((k) => { if (!keys.has(k)) flingingRef.current.delete(k); });
    tryUnlift();

    if (count === 0) {
      endLift();
      bannerResume('motion');
      phaseRef.current = 'hidden';
      stageOpacity.jump(0);
      stageX.jump(0);
      return;
    }

    if (closing) {
      endLift();
      bannerResume('motion');
      phaseRef.current = 'collapsing';
      // The opening in reverse: it shrinks as it goes back up.
      const leave = reduced ? REDUCED : LEAVE;
      go(contentOpacity, 0, { duration: 0.16, ease: EASE_OUT });
      go(openness, reduced ? 1 : 0, leave);
      go(stageOpacity, reduced ? 0 : 1, leave);
      go(stageY, reduced ? 0 : aboveScreen(hostRef.current), leave)
        .then(() => {
          if (!alive()) return;
          phaseRef.current = 'hidden';
          bannerFinish();
        });
      return;
    }

    const from = phaseRef.current;
    if (from === 'hidden') {
      // Start as a small drop above the screen's edge; every value is set now,
      // synchronously, so nothing below can start from a stale one.
      openness.jump(reduced ? 1 : 0);
      cardTargetRef.current = count * ROW_H;
      cardHeight.jump(count * ROW_H);
      stageX.jump(0);
      stageY.jump(reduced ? 0 : aboveScreen(hostRef.current));
      stageOpacity.jump(reduced ? 0 : 1);
      contentOpacity.jump(0);
      contentScale.jump(CONTENT_FROM);
    }

    // Between row counts, once open, the shape moves on the rows' own spring so
    // its edge stays on the last row.
    const opening = from === 'hidden' || from === 'collapsing';
    phaseRef.current = 'expanding';
    bannerPause('motion');
    Promise.all([
      // The rows run this spring from this moment (each Row starts its own
      // on the same render); its end is when they have settled.
      animate(0, 1, sp),
      go(stageY, 0, open),
      go(stageOpacity, 1, { duration: 0.14, ease: EASE_OUT }),
      go(openness, 1, open),
      go(cardHeight, (cardTargetRef.current = count * ROW_H), sp),
      go(contentScale, 1, open),
      go(contentOpacity, 1, { duration: 0.24, delay: opening && !reduced ? 0.12 : 0, ease: EASE_OUT }),
    ]).then(() => {
      if (!alive()) return;
      phaseRef.current = 'expanded';
      bannerMarkShown();
      bannerResume('motion');
    });
  }, [
    layoutKey, count, closing, endLift, tryUnlift, openness, cardHeight, stageX, stageY, stageOpacity,
    contentOpacity, contentScale,
  ]);

  // The whole banner is swiped (one notification): nothing new is promoted
  // into it from the moment the drag starts until it has gone or settled.
  const handleDragStart = useCallback(() => {
    draggedRef.current = true;
    bannerHold('swipe');
  }, []);

  // A release keeps the finger's speed: away if far or fast enough,
  // otherwise back to rest, both on a spring seeded with the drag velocity.
  const handleDragEnd = useCallback((_e, info) => {
    const { x: dx } = info.offset;
    const { x: vx } = info.velocity;
    const flung = Math.abs(dx) > SWIPE_DISTANCE || Math.abs(vx) > SWIPE_VELOCITY;
    if (!flung) {
      animate(stageX, 0, { type: 'spring', stiffness: 500, damping: 40, velocity: vx })
        .then(() => bannerRelease('swipe'));
      return;
    }
    const dir = (Math.abs(vx) > SWIPE_VELOCITY ? vx : dx) > 0 ? 1 : -1;
    const swiped = bannerSnapshot().items.map((i) => i.key);
    const run = ++runRef.current;
    swipingRef.current = true;
    animate(stageX, dir * (window.innerWidth * 0.6 + expandedWidth()), {
      type: 'spring', stiffness: 220, damping: 32, velocity: vx, restDelta: 2,
    });
    animate(stageOpacity, 0, { duration: 0.24, delay: 0.06, ease: EASE_IN }).then(() => {
      swipingRef.current = false;
      if (run !== runRef.current) { bannerRelease('swipe'); return; }
      // Gone: the banner is hidden again, and whatever comes next opens
      // from the top like any first notification.
      phaseRef.current = 'hidden';
      stageX.jump(0);
      swiped.forEach((key) => bannerDismissNow(key));
      bannerRelease('swipe');
    });
  }, [stageX, stageOpacity]);

  const wasDragged = useCallback(() => {
    const dragged = draggedRef.current;
    draggedRef.current = false;
    return dragged;
  }, []);

  return (
    <div ref={hostRef} className={styles.host} aria-live="polite">
      <motion.div
        className={styles.stage}
        // The stage is a full 380x192 box; only the clipped shell inside it
        // may take touches, or it would block the page under its empty area.
        style={{ x: stageX, y: stageY, opacity: stageOpacity, pointerEvents: 'none' }}
        drag={count === 1 ? 'x' : false}
        dragDirectionLock
        dragMomentum={false}
        dragElastic={0.9}
        onDragStart={handleDragStart}
        onDragEnd={handleDragEnd}
        onPointerDown={pressStart}
        onHoverStart={() => bannerPause('hover')}
        onHoverEnd={() => bannerResume('hover')}
      >
        <motion.div data-banner-frame className={styles.frame} style={{ clipPath: borderClip }} />
        <motion.div
          data-banner-shell
          className={styles.shell}
          style={{ clipPath: shellClip, pointerEvents: count ? 'auto' : 'none' }}
        >
          <motion.div data-banner-bg className={styles.backdrop} style={{ clipPath: shape }} />
          <motion.div
            data-banner-expanded
            className={styles.expanded}
            style={{ opacity: contentOpacity, scale: contentScale }}
          >
            <AnimatePresence initial={false}>
              {items.map((item, index) => (
                <Row
                  key={item.key}
                  item={item}
                  index={index}
                  last={index === count - 1}
                  enterFrom={enterFrom(index)}
                  spring={spring}
                  wasDragged={wasDragged}
                  swipeable={count > 1}
                  onSwipeStart={handleRowSwipeStart}
                  onSwipeEnd={handleRowSwipeEnd}
                  onFlingDone={handleRowFlingDone}
                  onSettled={tryUnlift}
                  track={trackRow}
                />
              ))}
            </AnimatePresence>
          </motion.div>
        </motion.div>
      </motion.div>
    </div>
  );
}
