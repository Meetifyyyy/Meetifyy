import { goneContent } from '@shared/api/apiClient';

/**
 * Takes deleted content out of every cached list the moment it is gone, rather
 * than when that list next refetches. See core/api/goneContent.
 */
export function dropDeletedContent(queryClient) {
  return goneContent.onDeleted(() => {
    for (const query of queryClient.getQueryCache().getAll()) {
      const { data, dataUpdatedAt } = query.state;
      const kept = goneContent.prune(data);
      // Same age: this trims what is cached, it is not a fetch.
      if (kept !== data) queryClient.setQueryData(query.queryKey, kept, { updatedAt: dataUpdatedAt });
    }
  });
}
