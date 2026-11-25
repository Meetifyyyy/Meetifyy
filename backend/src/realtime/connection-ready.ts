/**
 * Each socket's handshake work, so its events can wait for it.
 *
 * Nest calls `handleConnection` and binds the socket's event handlers in the
 * same tick, without awaiting the connect. The client fires `connect` as soon
 * as Socket.IO's own handshake completes, and immediately sends what a
 * (re)connect needs: missed-message catch-up, its queued sends, room joins.
 * Those reached the handlers while the session and profile lookups were still
 * running, found no `userId`, and were refused: catch-up then waited out a
 * retry backoff and the outbox its own, so every reconnect delayed messages
 * by seconds.
 *
 * A WeakMap rather than `socket.data`, which is meant to stay serialisable.
 */
const pending = new WeakMap<object, Promise<void>>();

/** Records the socket's connect work; settles (never rejects) when it ends. */
export function trackConnection(socket: object, work: Promise<void>): void {
  pending.set(
    socket,
    work.then(
      () => undefined,
      () => undefined,
    ),
  );
}

/** Resolves once the socket's connect work has finished, or at once. */
export function connectionSettled(socket: object): Promise<void> {
  return pending.get(socket) ?? Promise.resolve();
}
