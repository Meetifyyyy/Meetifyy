import { Logger } from '@nestjs/common';

/**
 * In-process messaging health numbers: counters and latency summaries.
 *
 * No dependency and no endpoint. Every `REPORT_INTERVAL_MS` one structured log
 * line goes out with what happened since the last one (counts, p50/p95/max
 * latencies), so delivery problems show up in the API logs as numbers instead
 * of as a user report. Nothing here ever holds message text, user ids or
 * tokens: only metric names, counts and durations.
 *
 * Process-wide on purpose (one replica = one set of numbers); the gateway,
 * the relay and the domain-event bus all record into the same instance.
 */

/** Counters, by name. */
export type MessagingCounter =
  | 'send.ok'
  | 'send.replayed'
  | 'send.rejected'
  | 'send.error'
  | 'send.recipients'
  | 'catchup.ok'
  | 'catchup.error'
  | 'catchup.messages'
  | 'socket.connect'
  | 'socket.disconnect'
  | 'relay.publish_failed'
  | 'domain.publish_failed';

/** Latency series, in milliseconds. */
export type MessagingTiming = 'send.persist_ms' | 'catchup.ms';

const REPORT_INTERVAL_MS = 5 * 60_000;
/** Samples kept per series between reports; enough for stable p95s. */
const MAX_SAMPLES = 2_000;

interface Series {
  count: number;
  sum: number;
  max: number;
  samples: number[];
}

export interface MessagingMetricsSnapshot {
  counters: Partial<Record<MessagingCounter, number>>;
  timings: Partial<
    Record<
      MessagingTiming,
      { count: number; avg: number; p50: number; p95: number; max: number }
    >
  >;
}

function percentile(sorted: number[], p: number): number {
  if (sorted.length === 0) return 0;
  const idx = Math.min(sorted.length - 1, Math.ceil(p * sorted.length) - 1);
  return sorted[Math.max(0, idx)];
}

export class MessagingMetrics {
  private counters = new Map<MessagingCounter, number>();
  private timings = new Map<MessagingTiming, Series>();
  private timer: ReturnType<typeof setInterval> | null = null;
  private readonly logger = new Logger('MessagingMetrics');

  increment(name: MessagingCounter, by = 1): void {
    this.counters.set(name, (this.counters.get(name) ?? 0) + by);
  }

  observe(name: MessagingTiming, ms: number): void {
    if (!Number.isFinite(ms) || ms < 0) return;
    const s = this.timings.get(name) ?? {
      count: 0,
      sum: 0,
      max: 0,
      samples: [],
    };
    s.count += 1;
    s.sum += ms;
    if (ms > s.max) s.max = ms;
    // Reservoir-free cap: past the cap, overwrite a pseudo-random slot so a
    // burst cannot grow memory and late samples still count.
    if (s.samples.length < MAX_SAMPLES) s.samples.push(ms);
    else s.samples[s.count % MAX_SAMPLES] = ms;
    this.timings.set(name, s);
  }

  snapshot(): MessagingMetricsSnapshot {
    const counters: MessagingMetricsSnapshot['counters'] = {};
    this.counters.forEach((v, k) => (counters[k] = v));
    const timings: MessagingMetricsSnapshot['timings'] = {};
    this.timings.forEach((s, k) => {
      const sorted = [...s.samples].sort((a, b) => a - b);
      timings[k] = {
        count: s.count,
        avg: Math.round((s.sum / s.count) * 10) / 10,
        p50: Math.round(percentile(sorted, 0.5)),
        p95: Math.round(percentile(sorted, 0.95)),
        max: Math.round(s.max),
      };
    });
    return { counters, timings };
  }

  /** Returns the numbers since the last call and starts a new window. */
  drain(): MessagingMetricsSnapshot {
    const snap = this.snapshot();
    this.counters = new Map();
    this.timings = new Map();
    return snap;
  }

  /** Starts the periodic log line; idempotent, never holds the process open. */
  startReporting(intervalMs = REPORT_INTERVAL_MS): void {
    if (this.timer) return;
    this.timer = setInterval(() => {
      const snap = this.drain();
      if (
        Object.keys(snap.counters).length === 0 &&
        Object.keys(snap.timings).length === 0
      )
        return;
      this.logger.log(`messaging ${JSON.stringify(snap)}`);
    }, intervalMs);
    this.timer.unref?.();
  }

  stopReporting(): void {
    if (this.timer) clearInterval(this.timer);
    this.timer = null;
  }
}

export const messagingMetrics = new MessagingMetrics();
