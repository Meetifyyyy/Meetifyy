import { useSyncExternalStore } from 'react';
import { goneContent } from '@shared/api/apiClient';

/** Whether `id` was deleted in this session; re-renders when it is. */
export function useIsGone(id) {
  return useSyncExternalStore(goneContent.onDeleted, () => goneContent.has(id));
}
