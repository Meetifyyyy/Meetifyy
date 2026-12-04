/**
 * Choices made on "Who can contact me", from the tap until the server has them.
 *
 * Outside the component because the panel can be left while a save is still
 * going. One request at a time, carrying whatever was chosen last: two requests
 * sent together can arrive in either order, and the older one could win.
 */
import { useSyncExternalStore } from 'react';

let chosen = {}; // what the page shows over the saved account
let waiting = {}; // not sent yet
let saving = false;
let refreshing = false;
const listeners = new Set();

function show(next) {
  chosen = next;
  listeners.forEach((l) => l());
}

function subscribe(listener) {
  listeners.add(listener);
  return () => listeners.delete(listener);
}

/** The choices to show over the account's saved settings. */
export const useContactChoices = () => useSyncExternalStore(subscribe, () => chosen);

/**
 * Hand over to the account's own copy. Called as the page opens, when nothing
 * is being saved: until then a choice just made outranks any read of the
 * account that began before it.
 */
export function forgetSavedChoices() {
  if (!saving) show({});
}

/**
 * Read the account again and show what it has, unless a choice was made here
 * meanwhile: that one is newer.
 *
 * @param {() => Promise<object|null>} read null when it could not be read
 */
export async function refreshChoices(read) {
  if (saving || refreshing) return;
  refreshing = true;
  const before = chosen;
  const user = await Promise.resolve(read()).catch(() => null);
  refreshing = false;
  if (user && chosen === before) forgetSavedChoices();
}

/**
 * @param {(changes: object) => Promise<boolean>} save false when refused
 * @param {() => void} onFailed a choice went back to what it was
 */
export async function chooseContact(key, value, save, onFailed) {
  show({ ...chosen, [key]: value });
  waiting[key] = value;
  if (saving) return;
  saving = true;
  while (Object.keys(waiting).length > 0) {
    const batch = waiting;
    waiting = {};
    const ok = await Promise.resolve(save(batch)).catch(() => false);
    if (ok !== false) continue;
    // A newer choice for the same setting is about to be tried: leave it.
    const back = Object.keys(batch).filter((k) => !(k in waiting));
    if (back.length === 0) continue;
    const next = { ...chosen };
    for (const k of back) delete next[k];
    show(next);
    onFailed();
  }
  saving = false;
}
