import { Module } from '@nestjs/common';
import { PrismaModule } from '../prisma/prisma.module';
import { ContentRetentionService } from './content-retention.service';

@Module({
  imports: [PrismaModule],
  providers: [ContentRetentionService],
})
export class ContentRetentionModule {}
