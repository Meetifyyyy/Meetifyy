import * as crypto from 'crypto';
import { deviceProofText } from '../device-proof';

/** A phone: one key pair that signs like the app's Keystore key does. */
export function fakePhone() {
  const { publicKey, privateKey } = crypto.generateKeyPairSync('ec', {
    namedCurve: 'prime256v1',
  });
  const spki = publicKey
    .export({ format: 'der', type: 'spki' })
    .toString('base64url');
  return {
    publicKey: spki,
    /** A fresh `x-device-proof` header over `subject`. */
    prove(subject: string): string {
      const nonce = crypto.randomBytes(16).toString('base64url');
      const signature = crypto
        .sign(
          'sha256',
          Buffer.from(deviceProofText(nonce, subject)),
          privateKey,
        )
        .toString('base64url');
      return `v1.${spki}.${nonce}.${signature}`;
    },
  };
}
