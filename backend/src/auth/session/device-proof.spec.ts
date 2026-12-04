import * as crypto from 'crypto';
import { verifyDeviceProof } from './device-proof';
import { fakePhone } from './testing/phone';

describe('verifyDeviceProof', () => {
  const phone = fakePhone();

  it('accepts what the phone signed, and names its key', () => {
    const proof = verifyDeviceProof(phone.prove('token-1'), 'token-1');
    expect(proof?.publicKey).toBe(phone.publicKey);
  });

  it('refuses a proof made for another token', () => {
    expect(verifyDeviceProof(phone.prove('token-1'), 'token-2')).toBeNull();
  });

  it("refuses another phone's signature under this phone's key", () => {
    const other = fakePhone().prove('token-1').split('.');
    other[1] = phone.publicKey;
    expect(verifyDeviceProof(other.join('.'), 'token-1')).toBeNull();
  });

  it('refuses a changed nonce', () => {
    const parts = phone.prove('token-1').split('.');
    parts[2] = crypto.randomBytes(16).toString('base64url');
    expect(verifyDeviceProof(parts.join('.'), 'token-1')).toBeNull();
  });

  it.each([undefined, null, '', 'v1', 'v1.a.b.c', 'x'.repeat(5000)])(
    'refuses malformed input',
    (header) => {
      expect(verifyDeviceProof(header, 'token-1')).toBeNull();
    },
  );

  it('refuses a key of another kind', () => {
    const { publicKey, privateKey } = crypto.generateKeyPairSync('ec', {
      namedCurve: 'secp256k1',
    });
    const spki = publicKey
      .export({ format: 'der', type: 'spki' })
      .toString('base64url');
    const nonce = crypto.randomBytes(16).toString('base64url');
    const signature = crypto
      .sign(
        'sha256',
        Buffer.from(`meetifyy.device-proof.v1\n${nonce}\ntoken-1`),
        privateKey,
      )
      .toString('base64url');
    expect(
      verifyDeviceProof(`v1.${spki}.${nonce}.${signature}`, 'token-1'),
    ).toBeNull();
  });
});
