import * as jwt from 'jsonwebtoken';
import { Reflector } from '@nestjs/core';
import {
  buildSessionGuard,
  httpContext,
} from '../../common/guards/testing/jwt-guard.fixture';
import {
  ACCESS_TOKEN_TTL_SECONDS,
  issueAccessToken,
  isOwnAccessToken,
  verifyAccessToken,
} from './access-token';

const claims = { userId: 'u1', email: 'a@b.c', sessionId: 's1' };

describe('access token', () => {
  afterEach(() => jest.useRealTimers());

  it('names its user and session, and is recognised as ours', () => {
    const token = issueAccessToken(claims);
    expect(verifyAccessToken(token)).toMatchObject(claims);
    expect(
      isOwnAccessToken(jwt.decode(token, { complete: true })?.header),
    ).toBe(true);
  });

  it('expires', () => {
    const token = issueAccessToken(claims);
    jest.useFakeTimers({
      now: Date.now() + (ACCESS_TOKEN_TTL_SECONDS + 1) * 1000,
    });
    expect(verifyAccessToken(token)).toBeNull();
  });

  it('refuses a changed, foreign or unsigned token', () => {
    const [h, , sig] = issueAccessToken(claims).split('.');
    const body = Buffer.from(
      JSON.stringify({ sub: 'u2', sid: 's1', email: 'x', exp: 9e9 }),
    ).toString('base64url');
    expect(verifyAccessToken(`${h}.${body}.${sig}`)).toBeNull();
    expect(
      verifyAccessToken(jwt.sign({ sid: 's1' }, 'other', { subject: 'u1' })),
    ).toBeNull();
    const none = jwt.sign({ sid: 's1', email: 'x' }, '', {
      algorithm: 'none',
      subject: 'u1',
    });
    expect(verifyAccessToken(none)).toBeNull();
  });

  it('works only with the session it was issued for', async () => {
    const guard = buildSessionGuard({
      findSession: () =>
        Promise.resolve({
          revoked: false,
          expiresAt: new Date(Date.now() + 60_000),
          userId: 'u1',
        }),
      user: { id: 'u1' },
      reflector: new Reflector(),
    });
    jest.spyOn(guard, 'validateToken').mockResolvedValue({
      id: 'u1',
      email: 'a@b.c',
      user_metadata: {},
      token: 't',
      sessionId: 's1',
    });
    const request = (sessionId: string) =>
      httpContext({
        cookies: {},
        headers: { authorization: 'Bearer t', 'x-session-id': sessionId },
        method: 'GET',
      });
    await expect(guard.canActivate(request('s1'))).resolves.toBe(true);
    await expect(guard.canActivate(request('another'))).rejects.toThrow(
      'Session has been signed out',
    );
  });
});
