import { Prisma } from '@prisma/client';
import { ERASABLE_CONTENT } from './content-retention.service';

/**
 * Deleted content is handled one way (CLAUDE.md, "Deleted content"). A model
 * that can be soft-deleted is either erased by ContentRetentionService or
 * listed here with the reason it is not.
 */
const NOT_CONTENT: Readonly<Record<string, string>> = {
  College: 'reference data, managed by admins',
  User: 'account deletion has its own purge',
  ConversationParticipant: 'one person hiding a chat from their own list',
  Message: 'unsending moves the original to UnsentMessage',
  CrewActivity: 'cancelled or ended, never deleted by a person',
  Notification: 'not written by a person',
};

describe('every deletable kind of content is erased the same way', () => {
  it.each(
    Prisma.dmmf.datamodel.models
      .filter((m) => m.fields.some((f) => f.name === 'deletedAt'))
      .map((m) => m.name),
  )('%s', (model) => {
    expect(model in ERASABLE_CONTENT || model in NOT_CONTENT).toBe(true);
  });
});
