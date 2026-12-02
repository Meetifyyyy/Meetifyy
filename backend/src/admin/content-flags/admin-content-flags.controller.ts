import {
  Body,
  Controller,
  Get,
  Param,
  ParseUUIDPipe,
  Post,
  Query,
  Req,
  UseGuards,
} from '@nestjs/common';
import { AdminJwtGuard } from '../../common/guards/admin-jwt.guard';
import { PageLimitPipe, PageNumberPipe } from '../../common/pagination';
import type { AdminRequest } from '../../common/types/authenticated-request';
import { AdminContentFlagsService } from './admin-content-flags.service';
import {
  BulkContentFlagDto,
  ContentFlagDecisionDto,
} from './content-flags.dto';

/**
 * Findings of automated content moderation, for people to decide on. Every
 * POST here is also recorded by AuditInterceptor; decisions additionally
 * write their own `CONTENT_<DECISION>` audit row.
 */
@UseGuards(AdminJwtGuard)
@Controller('admin/content-flags')
export class AdminContentFlagsController {
  constructor(private readonly flags: AdminContentFlagsService) {}

  @Get()
  list(
    // Plain strings, as a query string is: the service validates them.
    @Query('status') status?: string,
    @Query('severity') severity?: string,
    @Query('targetType') targetType?: string,
    @Query('source') source?: string,
    @Query('category') category?: string,
    @Query('page', new PageNumberPipe({ max: 1000 })) page?: number,
    @Query('limit', new PageLimitPipe({ default: 20, max: 100 }))
    limit?: number,
  ) {
    return this.flags.list({
      status,
      severity,
      targetType,
      source,
      category,
      page,
      limit,
    });
  }

  @Get('stats')
  stats() {
    return this.flags.stats();
  }

  @Get(':id')
  detail(@Param('id', ParseUUIDPipe) id: string) {
    return this.flags.detail(id);
  }

  @Post('bulk')
  bulk(@Body() dto: BulkContentFlagDto, @Req() req: AdminRequest) {
    return this.flags.bulk(dto, { adminId: req.admin.id });
  }

  @Post(':id/decision')
  decide(
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: ContentFlagDecisionDto,
    @Req() req: AdminRequest,
  ) {
    return this.flags.decide(id, dto, { adminId: req.admin.id });
  }
}
