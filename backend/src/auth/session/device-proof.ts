import * as crypto from 'crypto';

/**
 * Proof that a request was made by the phone that signed in.
 *
 * The installed app holds a P-256 private key in the Android Keystore, which
 * signs but never gives the key out. It sends one header:
 *
 *   x-device-proof: v1.<public key>.<nonce>.<signature>
 *
 * (base64url; the key as SPKI DER, the signature as DER) over the text below.
 * The session row remembers the public key, so a refresh token copied off the
 * phone is worth nothing anywhere else.
 */
export const DEVICE_PROOF_HEADER = 'x-device-proof';

/** What a sign-in signs, where a renewal signs its refresh token. */
export const SIGN_IN_SUBJECT = 'sign-in';

/**
 * What a browser signs at a renewal, with a key its page can use but not read.
 * The page cannot see its refresh cookie, so it signs the CSRF token beside it.
 * Sent in the body as `deviceProof`, with the raw signature WebCrypto makes.
 */
export const browserSubject = (csrfToken: string) => `renew:${csrfToken}`;

export interface DeviceProof {
  publicKey: string;
  /** Random per request: a captured proof cannot be used a second time. */
  nonce: string;
}

const FORMAT =
  /^v1\.([A-Za-z0-9_-]{80,200})\.([A-Za-z0-9_-]{22,64})\.([A-Za-z0-9_-]{60,120})$/;

/** The text a proof signs. */
export function deviceProofText(nonce: string, subject: string): string {
  return `meetifyy.device-proof.v1\n${nonce}\n${subject}`;
}

/** The proof, or null unless it is well formed and signs exactly `subject`. */
export function verifyDeviceProof(
  header: string | null | undefined,
  subject: string,
  dsaEncoding: 'der' | 'ieee-p1363' = 'der',
): DeviceProof | null {
  const match = header ? FORMAT.exec(header) : null;
  if (!match) return null;
  const [, encodedKey, nonce, signature] = match;
  try {
    const key = crypto.createPublicKey({
      key: Buffer.from(encodedKey, 'base64url'),
      format: 'der',
      type: 'spki',
    });
    if (
      key.asymmetricKeyType !== 'ec' ||
      key.asymmetricKeyDetails?.namedCurve !== 'prime256v1'
    ) {
      return null;
    }
    const valid = crypto.verify(
      'sha256',
      Buffer.from(deviceProofText(nonce, subject)),
      { key, dsaEncoding },
      Buffer.from(signature, 'base64url'),
    );
    if (!valid) return null;
    return {
      // Re-encoded, so one key always has one spelling.
      publicKey: key
        .export({ format: 'der', type: 'spki' })
        .toString('base64url'),
      nonce,
    };
  } catch {
    return null;
  }
}
