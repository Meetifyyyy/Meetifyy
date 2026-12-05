/** The introduction this build ships. Raise it with the backend's and the app's. */
export const INTRODUCTION_VERSION = 1;

/**
 * Which introduction version this account still has to see, or 0 for none.
 *
 * Decided from the server's `introduction` on the session, never from anything
 * this browser keeps for itself:
 * - a version the server does not know yet cannot be finished, so it is not
 *   asked for (the website and the API deploy separately);
 * - a server that sends no status at all predates the introduction;
 * - the profile this device saved earlier (`fromCache`) is not an answer. One
 *   without a status is from before the introduction existed, and that account
 *   has not seen it.
 */
export function dueIntroduction(user, fromCache = false) {
  const status = user?.introduction;
  if (!status) return user && fromCache ? INTRODUCTION_VERSION : 0;
  const version = Math.min(INTRODUCTION_VERSION, status.version);
  return status.completedVersion >= version ? 0 : version;
}
