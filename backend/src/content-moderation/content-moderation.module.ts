import { Global, Module } from '@nestjs/common';
import { registerProducerQueue } from '../common/queues/producer-queue';
import { NotificationsModule } from '../notifications/notifications.module';
import { PrismaModule } from '../prisma/prisma.module';
import { CONTENT_MODERATION_QUEUE } from './content-moderation.constants';
import { ContentModerationProcessor } from './content-moderation.processor';
import { ContentModerationService } from './content-moderation.service';
import { AzureContentSafetyProvider } from './providers/azure-content-safety.provider';
import { ModerationActionsService } from './moderation-actions.service';
import { OpenAiModerationProvider } from './providers/openai.provider';

/**
 * Automated content checks whose findings go to people in the admin portal.
 * Off unless CONTENT_MODERATION_MODE is `shadow` or `enforce`.
 *
 * Global, like VerificationAccessModule: the feature services that screen
 * content (posts, comments, confessions, communities, profiles, campus
 * events) inject ContentModerationService as @Optional() without importing
 * this module, so their own specs keep building them by hand.
 *
 * StorageService (for signing image URLs) and MediaCleanupService come from
 * the global UploadsModule; DomainEventService from the global EventsModule.
 */
@Global()
@Module({
  imports: [
    PrismaModule,
    NotificationsModule,
    registerProducerQueue({ name: CONTENT_MODERATION_QUEUE }),
  ],
  providers: [
    ContentModerationService,
    ContentModerationProcessor,
    ModerationActionsService,
    OpenAiModerationProvider,
    AzureContentSafetyProvider,
  ],
  exports: [ContentModerationService, ModerationActionsService],
})
export class ContentModerationModule {}
