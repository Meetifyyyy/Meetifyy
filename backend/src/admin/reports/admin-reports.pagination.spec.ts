import type { Server } from 'http';
import type { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { createPaginationApp } from '../../common/testing/pagination-app';
import { AdminReportsController } from './admin-reports.controller';
import { AdminReportsService } from './admin-reports.service';
import { ModerationService } from '../../moderation/moderation.service';
import { AdminJwtGuard } from '../../common/guards/admin-jwt.guard';
import { AdminContentFlagsService } from '../content-flags/admin-content-flags.service';
import { stub } from '../../common/testing/stub';

describe('AdminReportsController pagination', () => {
  let app: INestApplication<Server>;
  const listReports = jest.fn((..._args: unknown[]) => Promise.resolve({}));

  beforeAll(async () => {
    app = await createPaginationApp({
      controller: AdminReportsController,
      guards: [AdminJwtGuard],
      providers: [
        { provide: ModerationService, useValue: { listReports } },
        { provide: AdminReportsService, useValue: {} },
        {
          provide: AdminContentFlagsService,
          useValue: stub<AdminContentFlagsService>(),
        },
      ],
      // As main.ts runs: the global pipe converts query numbers first.
      validate: true,
    });
  });

  afterAll(async () => {
    await app.close();
  });

  beforeEach(() => jest.clearAllMocks());

  const firstArg = (
    fn: jest.Mock<Promise<object>, unknown[]>,
  ): { page?: number; limit?: number } =>
    fn.mock.calls[0][0] as { page?: number; limit?: number };

  it.each([['/admin/reports', listReports, 20]])(
    'bounds page and limit on %s',
    async (url, fn, defaultLimit) => {
      await request(app.getHttpServer())
        .get(`${url}?page=99999999&limit=100000`)
        .expect(200);
      expect(firstArg(fn)).toMatchObject({ page: 1000, limit: 100 });

      fn.mockClear();
      await request(app.getHttpServer())
        .get(`${url}?page=abc&limit=-2`)
        .expect(200);
      expect(firstArg(fn)).toMatchObject({ page: 1, limit: defaultLimit });
    },
  );
});
