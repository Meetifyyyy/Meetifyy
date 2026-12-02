import type { Server } from 'http';
import type { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { createPaginationApp } from '../../common/testing/pagination-app';
import { AdminJwtGuard } from '../../common/guards/admin-jwt.guard';
import { AdminContentFlagsController } from './admin-content-flags.controller';
import { AdminContentFlagsService } from './admin-content-flags.service';

describe('AdminContentFlagsController', () => {
  let app: INestApplication<Server>;
  const list = jest.fn((..._args: unknown[]) => Promise.resolve({}));
  const decide = jest.fn((..._args: unknown[]) => Promise.resolve({}));

  beforeAll(async () => {
    app = await createPaginationApp({
      controller: AdminContentFlagsController,
      guards: [AdminJwtGuard],
      providers: [
        { provide: AdminContentFlagsService, useValue: { list, decide } },
      ],
      validate: true,
    });
  });

  afterAll(async () => {
    await app.close();
  });

  beforeEach(() => jest.clearAllMocks());

  it('bounds page and limit on the list', async () => {
    await request(app.getHttpServer())
      .get('/admin/content-flags?page=2&limit=500&status=OPEN')
      .expect(200);
    expect(list).toHaveBeenCalledWith(
      expect.objectContaining({ page: 2, limit: 100, status: 'OPEN' }),
    );
  });

  it('validates a decision before it reaches the service', async () => {
    const id = '00000000-0000-4000-8000-000000000001';
    await request(app.getHttpServer())
      .post(`/admin/content-flags/${id}/decision`)
      .send({ decision: 'DELETE_EVERYTHING' })
      .expect(400);
    await request(app.getHttpServer())
      .post('/admin/content-flags/not-a-uuid/decision')
      .send({ decision: 'DISMISSED' })
      .expect(400);
    expect(decide).not.toHaveBeenCalled();
  });
});
