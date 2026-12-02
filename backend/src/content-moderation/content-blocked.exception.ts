import { UnprocessableEntityException } from '@nestjs/common';

/**
 * The content was refused before it was saved. Only the narrow BLOCK cases of
 * the policy reach this, and only in `enforce` mode. The message is the same
 * whatever the reason, so it reveals nothing about what the classifier saw.
 */
export class ContentBlockedException extends UnprocessableEntityException {
  constructor() {
    super({
      statusCode: 422,
      code: 'content_blocked',
      message:
        "This can't be shared because it goes against Meetifyy's community guidelines.",
    });
  }
}
