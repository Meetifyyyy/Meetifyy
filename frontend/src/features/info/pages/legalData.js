import { legalApi } from '@shared/api/apiClient';

/**
 * The last API answers, kept for the life of the tab so a legal page opened
 * again, or from a link that was pointed at first, starts with its final text.
 */
export const documentCache = new Map();
export const historyCache = new Map();

const pending = new Map();

/** Fetches the published document and its versions; one request at a time. */
export function fetchLegalDocument(type) {
  if (!pending.has(type)) {
    const request = Promise.allSettled([legalApi.getDocument(type), legalApi.listVersions(type)]).then(
      ([current, versions]) => {
        pending.delete(type);
        if (current.status === 'fulfilled' && current.value?.content) {
          documentCache.set(type, { ...current.value, source: 'api' });
        }
        if (versions.status === 'fulfilled' && Array.isArray(versions.value)) {
          historyCache.set(type, versions.value);
        }
      },
    );
    pending.set(type, request);
  }
  return pending.get(type);
}

export function warmLegalDocument(type) {
  return documentCache.has(type) ? Promise.resolve() : fetchLegalDocument(type);
}
