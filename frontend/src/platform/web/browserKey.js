/**
 * This browser's identity towards the API: a P-256 key the page can sign with
 * but never read. The server ties the session to it at the first renewal, so
 * copied cookies cannot be renewed anywhere else
 * (backend/src/auth/session/device-proof.ts has the format and the rules).
 *
 * In its own database, so clearing cached data and signing out leave it alone.
 */
const DB = 'meetifyy-browser-key';
const STORE = 'keys';
const WAIT_MS = 3000;

const done = (request) => new Promise((resolve, reject) => {
  request.onsuccess = () => resolve(request.result);
  request.onerror = () => reject(request.error);
});

async function keyPair() {
  const open = indexedDB.open(DB, 1);
  open.onupgradeneeded = () => open.result.createObjectStore(STORE);
  const db = await done(open);
  try {
    const read = () => done(db.transaction(STORE).objectStore(STORE).get('key'));
    const held = await read();
    if (held) return held;
    const made = await crypto.subtle.generateKey({ name: 'ECDSA', namedCurve: 'P-256' }, false, ['sign', 'verify']);
    // `add`, then read back: when two tabs make one at once, both use the first.
    await done(db.transaction(STORE, 'readwrite').objectStore(STORE).add(made, 'key')).catch(() => {});
    return await read();
  } finally {
    db.close();
  }
}

const encode = (buffer) => btoa(String.fromCharCode(...new Uint8Array(buffer)))
  .replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');

async function sign(csrfToken) {
  const { publicKey, privateKey } = await keyPair();
  const nonce = encode(crypto.getRandomValues(new Uint8Array(16)));
  const text = new TextEncoder().encode(`meetifyy.device-proof.v1\n${nonce}\nrenew:${csrfToken}`);
  const [spki, signature] = await Promise.all([
    crypto.subtle.exportKey('spki', publicKey),
    crypto.subtle.sign({ name: 'ECDSA', hash: 'SHA-256' }, privateKey, text),
  ]);
  return `v1.${encode(spki)}.${nonce}.${encode(signature)}`;
}

/**
 * The proof for one renewal, or null when this browser cannot sign.
 *
 * Never on Apple's browsers: they delete a site's stored data after a week
 * without a visit but keep its cookies, which would sign people out.
 */
export async function proveBrowser(csrfToken) {
  if (!csrfToken || !globalThis.crypto?.subtle || !globalThis.indexedDB) return null;
  if (navigator.vendor?.startsWith('Apple')) return null;
  let timer;
  const tooLong = new Promise((resolve) => { timer = setTimeout(resolve, WAIT_MS, null); });
  try {
    return await Promise.race([sign(csrfToken), tooLong]);
  } catch {
    return null;
  } finally {
    clearTimeout(timer);
  }
}
