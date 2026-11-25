import { config } from '../config';

/** A storage key this server writes: `<folder>/<name>`, safe characters only. */
export function isSafeStorageKey(key: string): boolean {
  return (
    typeof key === 'string' && /^[a-zA-Z0-9_-]+\/[a-zA-Z0-9._-]+$/.test(key)
  );
}

/**
 * The storage key a message's `mediaUrl` names, in any of the forms a client
 * sends (`/api/media/<key>`, an absolute API URL, a bare key, or the public
 * storage host), or null when it names nothing this server stores.
 */
export function storedMediaKeyFromUrl(value: unknown): string | null {
  if (typeof value !== 'string' || !value) return null;
  const path = value.split(/[?#]/)[0];
  const viaApi = /\/api\/media\/([a-zA-Z0-9_-]+\/[a-zA-Z0-9._-]+)$/.exec(path);
  if (viaApi) return viaApi[1];
  if (isSafeStorageKey(path)) return path;
  const base = config.storage.publicUrl?.replace(/\/+$/, '');
  if (base && path.startsWith(`${base}/`)) {
    const key = path.slice(base.length + 1);
    return isSafeStorageKey(key) ? key : null;
  }
  return null;
}
