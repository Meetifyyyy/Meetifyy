const WAIT_MS = 10_000;

/**
 * Runs `run` while no other tab of this browser is inside it. The tabs share
 * one set of session cookies, and two renewals sent with the same cookie look
 * to the server like a copied one. A tab that never lets go is not waited for.
 */
export async function oneAtATime(run) {
  const locks = globalThis.navigator?.locks;
  if (!locks) return run();
  let started = false;
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), WAIT_MS);
  try {
    return await locks.request('meetifyy-session', { signal: controller.signal }, () => {
      started = true;
      clearTimeout(timer);
      return run();
    });
  } catch (err) {
    if (started) throw err;
    return run();
  } finally {
    clearTimeout(timer);
  }
}
