import { Module } from '@nestjs/common';
import { PrismaModule } from '../../prisma/prisma.module';
import { AdminUsersModule } from '../users/admin-users.module';
import { AdminContentFlagsController } from './admin-content-flags.controller';
import { AdminContentFlagsService } from './admin-content-flags.service';

/**
 * The admin portal's content-moderation queue. ModerationActionsService comes
 * from the global ContentModerationModule, StorageService from the global
 * UploadsModule.
 */
@Module({
  imports: [PrismaModule, AdminUsersModule],
  controllers: [AdminContentFlagsController],
  providers: [AdminContentFlagsService],
  exports: [AdminContentFlagsService],
})
export class AdminContentFlagsModule {}
