import type { ConfigService } from '@nestjs/config';
import { stub } from '../common/testing/stub';
import { SupabaseService } from './supabase.service';

jest.mock('../config', () => ({
  config: {
    auth: {
      supabase: {
        url: 'http://auth.test',
        serviceRoleKey: 'service-key',
        anonKey: 'anon-key',
      },
    },
  },
}));

/** The real library, against a slow provider. */
describe('SupabaseService.sessionClient', () => {
  const realFetch = global.fetch;
  afterEach(() => {
    global.fetch = realFetch;
  });

  it('gives two simultaneous renewals their own tokens', async () => {
    global.fetch = jest.fn(async (_url: unknown, init?: RequestInit) => {
      const body = JSON.parse(init?.body as string) as {
        refresh_token: string;
      };
      const owner = body.refresh_token;
      await new Promise((resolve) => setTimeout(resolve, 30));
      const part = (value: object) =>
        Buffer.from(JSON.stringify(value)).toString('base64url');
      const exp = Math.floor(Date.now() / 1000) + 3600;
      return new Response(
        JSON.stringify({
          access_token: `${part({ alg: 'HS256' })}.${part({ sub: owner, exp })}.c2ln`,
          refresh_token: `${owner}-next`,
          expires_in: 3600,
          token_type: 'bearer',
          user: { id: owner },
        }),
        { status: 200, headers: { 'content-type': 'application/json' } },
      );
    });
    const service = new SupabaseService(stub<ConfigService>());
    service.onModuleInit();

    const owners = await Promise.all(
      ['alice', 'bob', 'carol'].map(async (token) => {
        const { data } = await service
          .sessionClient()
          .auth.refreshSession({ refresh_token: token });
        return data.session?.user.id;
      }),
    );

    expect(owners).toEqual(['alice', 'bob', 'carol']);
  });
});
