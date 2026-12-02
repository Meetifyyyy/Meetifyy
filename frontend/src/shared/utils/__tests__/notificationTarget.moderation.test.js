import { describe, expect, it } from 'vitest';
import { notificationTargetPath } from '../notificationTarget';

/**
 * Notices from Meetifyy moderation must never open the content they are about:
 * after a removal it is gone, and a warning is about the author, not a page.
 */
describe('notificationTargetPath - moderation notices', () => {
  const notice = (kind, extra = {}) => ({
    type: 'SYSTEM',
    entityType: 'POST',
    entityId: 'post-1',
    metadata: { kind, removedBy: 'meetifyy', actorName: 'Meetifyy', ...extra },
  });

  it.each(['content_removed', 'moderation_warning'])('%s opens nothing on its own', (kind) => {
    expect(notificationTargetPath(notice(kind))).toBeNull();
  });

  it('opens the community when the notice names one', () => {
    expect(
      notificationTargetPath(notice('moderation_warning', { communityId: 'c-1' })),
    ).toBe('/communities/c-1');
  });
});
