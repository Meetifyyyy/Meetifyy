import { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import PropTypes from 'prop-types';
import { Link, useNavigate, useSearchParams } from 'react-router-dom';
import StaticDocLayout from './StaticDocLayout';
import { useForceLightTheme } from '@shared/hooks/useForceLightTheme';
import styles from './StaticDocLayout.module.css';
import { LEGAL_DOCUMENTS } from './legalDocuments';
import { documentCache, fetchLegalDocument, historyCache } from './legalData';
import { legalApi } from '@shared/api/apiClient';
import {
  hardenExternalLinks,
  makeInternalLinkHandler,
  wrapTablesForScroll,
} from '@shared/utils/legalHtmlLinks';

/**
 * A date for display. A bare "2026-08-27" (the static fallback) is read as a
 * local calendar day so no timezone can shift it; anything else is an ISO
 * timestamp from the API.
 */
export function formatLegalDate(value) {
  if (!value) return undefined;
  if (/^\d{4}-\d{2}-\d{2}$/.test(value)) {
    const [y, m, d] = value.split('-').map(Number);
    return new Date(y, m - 1, d).toLocaleDateString(undefined, {
      day: 'numeric',
      month: 'long',
      year: 'numeric',
    });
  }
  const date = new Date(value);
  if (Number.isNaN(date.getTime())) return undefined;
  return date.toLocaleDateString(undefined, {
    day: 'numeric',
    month: 'long',
    year: 'numeric',
  });
}

/** The bundled copy of a document, shaped like the API's answer. */
function staticDocument(documentType) {
  const doc = LEGAL_DOCUMENTS[documentType];
  return doc ? { ...doc, source: 'static' } : null;
}

const ENTITIES = { amp: '&', lt: '<', gt: '>', quot: '"', '#39': "'", nbsp: ' ' };

/**
 * The document's section headings, read from its HTML so the "On this page"
 * list is there in the first frame and can never disagree with the text.
 */
function sectionsOf(html) {
  const seen = new Set();
  return [...(html ?? '').matchAll(/<h2\b[^>]*>([\s\S]*?)<\/h2>/gi)].map((match, index) => {
    const text = match[1]
      .replace(/<[^>]+>/g, '')
      .replace(/&(#39|[a-z]+);/g, (whole, name) => ENTITIES[name] ?? whole)
      .trim();
    const base = text.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '') || `section-${index + 1}`;
    let id = base;
    for (let n = 2; seen.has(id); n += 1) id = `${base}-${n}`;
    seen.add(id);
    return { id, text };
  });
}

/**
 * A public legal page.
 *
 * The text is the CURRENT published version from `/api/legal/documents/:type`
 * (admin-managed). The bundled copy in legalDocuments.js is a fallback: it is
 * painted while the first request is in flight and kept if the API cannot be
 * reached, so the page never shows an error where it could show the Terms.
 *
 * `?version=N` shows an older published version read-only, under a banner that
 * says so. The "Previous versions" list at the bottom links to those.
 *
 * Every endpoint used here is unauthenticated, so this works signed out and for
 * a user held behind the update screen.
 */
export default function LegalDocumentPage({
  documentType,
  badge,
  fallbackTitle,
  children,
}) {
  useForceLightTheme();
  const [searchParams] = useSearchParams();
  const requestedVersion = Number.parseInt(searchParams.get('version') ?? '', 10);

  const [doc, setDoc] = useState(
    () => documentCache.get(documentType) ?? staticDocument(documentType),
  );
  const [history, setHistory] = useState(() => historyCache.get(documentType) ?? []);
  const [older, setOlder] = useState({ state: 'idle', doc: null });
  const contentRef = useRef(null);
  const navigate = useNavigate();

  const handleContentClick = useMemo(
    () => makeInternalLinkHandler(navigate),
    [navigate],
  );

  // Another document on the same page: its text is there in the same frame.
  const [shownType, setShownType] = useState(documentType);
  if (shownType !== documentType) {
    setShownType(documentType);
    setDoc(documentCache.get(documentType) ?? staticDocument(documentType));
    setHistory(historyCache.get(documentType) ?? []);
    setOlder({ state: 'idle', doc: null });
  }

  useEffect(() => {
    let cancelled = false;
    // On failure the bundled copy (or the last good answer) stays on screen.
    fetchLegalDocument(documentType).then(() => {
      if (cancelled) return;
      if (documentCache.has(documentType)) setDoc(documentCache.get(documentType));
      if (historyCache.has(documentType)) setHistory(historyCache.get(documentType));
    });
    return () => {
      cancelled = true;
    };
  }, [documentType]);

  // The live version's number, once the server has said what it is. The
  // bundled fallback is not a version anyone published, so it never counts.
  const currentVersionNumber =
    doc?.source === 'api' && Number.isInteger(doc.versionNumber)
      ? doc.versionNumber
      : history.find((v) => v.isCurrent)?.versionNumber;

  // A specific version, when one is asked for and it is not the live one.
  const viewingOlder =
    Number.isInteger(requestedVersion) &&
    requestedVersion > 0 &&
    currentVersionNumber !== requestedVersion;

  useEffect(() => {
    if (!viewingOlder) {
      setOlder({ state: 'idle', doc: null });
      return undefined;
    }
    let cancelled = false;
    setOlder({ state: 'loading', doc: null });
    legalApi
      .getVersion(documentType, requestedVersion)
      .then((res) => {
        if (cancelled) return;
        if (res?.isCurrent) {
          // Asked for the live version by number: just show the page.
          navigate({ search: '' }, { replace: true });
          return;
        }
        setOlder({ state: 'ready', doc: res });
      })
      .catch(() => {
        if (!cancelled) setOlder({ state: 'error', doc: null });
      });
    return () => {
      cancelled = true;
    };
  }, [viewingOlder, documentType, requestedVersion, navigate]);

  // Moving between versions is a new page to the reader: start at the top.
  const firstRenderRef = useRef(true);
  useEffect(() => {
    if (firstRenderRef.current) {
      firstRenderRef.current = false;
      return;
    }
    window.scrollTo({ top: 0, behavior: 'instant' });
  }, [requestedVersion]);

  const shown = viewingOlder ? older.doc : doc;

  const sections = useMemo(() => sectionsOf(shown?.content), [shown?.content]);
  const [activeSection, setActiveSection] = useState(null);
  useLayoutEffect(() => {
    hardenExternalLinks(contentRef.current);
    wrapTablesForScroll(contentRef.current);
    // The stored HTML is sanitized and carries no ids.
    const headings = contentRef.current
      ? [...contentRef.current.querySelectorAll('h2')]
      : [];
    headings.forEach((heading, index) => {
      if (sections[index]) heading.id = sections[index].id;
    });
    setActiveSection(null);

    // A link straight to a section (the Play Console account-deletion URL is
    // /privacy-policy#how-to-delete-your-meetifyy-account). The browser looked
    // for the id before it existed, so jump to it now that it does, and again
    // once web fonts have loaded: they reflow the text above and would
    // otherwise leave the section a few hundred pixels off.
    const hashId = decodeURIComponent(window.location.hash.slice(1));
    if (hashId && sections.some((section) => section.id === hashId)) {
      const jump = () => document.getElementById(hashId)?.scrollIntoView({ block: 'start' });
      jump();
      document.fonts?.ready.then(() => requestAnimationFrame(jump));
    }

    if (headings.length === 0 || typeof IntersectionObserver === 'undefined') {
      return undefined;
    }
    // A heading is "current" once it has passed under the navbar, until the
    // next one does.
    const observer = new IntersectionObserver(
      (entries) => {
        const visible = entries
          .filter((entry) => entry.isIntersecting)
          .sort((a, b) => a.boundingClientRect.top - b.boundingClientRect.top);
        if (visible[0]) setActiveSection(visible[0].target.id);
      },
      { rootMargin: '-80px 0px -65% 0px' },
    );
    headings.forEach((heading) => observer.observe(heading));
    return () => observer.disconnect();
  }, [shown?.content, sections]);

  const goToSection = useCallback((event, id) => {
    const target = document.getElementById(id);
    if (!target) return;
    event.preventDefault();
    const reduce = window.matchMedia?.('(prefers-reduced-motion: reduce)').matches;
    target.scrollIntoView({ behavior: reduce ? 'auto' : 'smooth', block: 'start' });
    setActiveSection(id);
  }, []);

  // Published or archived versions other than the one on screen.
  const previous = history.filter((v) =>
    viewingOlder ? v.versionNumber !== requestedVersion : !v.isCurrent,
  );

  const lastUpdated = shown?.lastUpdatedAt ?? shown?.publishedAt;

  // "Older version" is a claim, so it waits for evidence: the version itself
  // came back as not current, or the server has named a different live one.
  // Until then (only the static fallback on screen, N possibly the current
  // version) the page shows its loading state without the banner.
  const showOlderBanner =
    viewingOlder &&
    ((older.state === 'ready' && older.doc && !older.doc.isCurrent) ||
      (currentVersionNumber !== undefined && older.state !== 'loading'));

  return (
    <StaticDocLayout
      badge={badge}
      title={shown?.title || doc?.title || fallbackTitle}
      subtitle={shown?.subtitle || (viewingOlder ? undefined : doc?.subtitle) || undefined}
      effectiveDate={formatLegalDate(lastUpdated)}
      effectiveFrom={formatLegalDate(shown?.effectiveAt)}
      legal
      aside={
        sections.length > 2 && (
          <nav className={styles.toc} aria-label="On this page">
            <p className={styles.tocTitle}>On this page</p>
            <ol className={styles.tocList}>
              {sections.map((section) => (
                <li key={section.id}>
                  <a
                    href={`#${section.id}`}
                    className={styles.tocLink}
                    aria-current={activeSection === section.id ? 'location' : undefined}
                    onClick={(event) => goToSection(event, section.id)}
                  >
                    {section.text}
                  </a>
                </li>
              ))}
            </ol>
          </nav>
        )
      }
    >
      {showOlderBanner && (
        <div className={styles.olderBanner} role="status">
          <strong>This is an older version.</strong>{' '}
          {older.doc
            ? `Version ${older.doc.versionNumber}${
                older.doc.effectiveAt
                  ? `, effective ${formatLegalDate(older.doc.effectiveAt)}`
                  : ''
              }. It is no longer in effect.`
            : 'It is no longer in effect.'}{' '}
          <Link to={{ search: '' }} className={styles.olderBannerLink}>
            View the current version
          </Link>
        </div>
      )}

      {viewingOlder && older.state === 'loading' && (
        <div className={styles.docState} aria-busy="true" aria-label="Loading this version">
          {[0, 1, 2, 3, 4].map((i) => (
            <div
              key={i}
              className={styles.docSkeletonLine}
              style={{ maxWidth: i % 3 === 2 ? '22rem' : '34rem' }}
            />
          ))}
        </div>
      )}

      {viewingOlder && older.state === 'error' && (
        <div className={styles.docState} role="alert">
          <h2 className={styles.docStateTitle}>We could not load that version</h2>
          <p>It may not exist, or the connection dropped. The current version is always available.</p>
        </div>
      )}

      {shown?.content && (
        <div
          ref={contentRef}
          className={styles.docHtml}
          onClick={handleContentClick}
          // Sanitized on write by the admin save path (sanitizeArticleHtml), or
          // the bundled static copy, which was taken from such a version.
          dangerouslySetInnerHTML={{ __html: shown.content }}
        />
      )}

      {/* Page chrome that is app behaviour rather than document text, e.g.
          the Cookie Policy's storage-preferences control. */}
      {!viewingOlder && children}

      {previous.length > 0 && (
        <section className={styles.versionsSection} aria-labelledby="legal-previous-versions">
          <h2 id="legal-previous-versions" className={styles.versionsTitle}>
            Previous versions
          </h2>
          <ul className={styles.versionList}>
            {viewingOlder && history.some((v) => v.isCurrent) && (
              <li>
                <Link to={{ search: '' }} className={styles.versionItem}>
                  <span className={styles.versionHead}>
                    Current version
                    <span className={styles.versionBadge}>In effect</span>
                  </span>
                </Link>
              </li>
            )}
            {previous
              .filter((v) => !v.isCurrent)
              .map((v) => (
                <li key={v.versionId}>
                  <Link
                    to={{ search: `?version=${v.versionNumber}` }}
                    className={styles.versionItem}
                  >
                    <span className={styles.versionHead}>
                      Version {v.versionNumber}
                      {v.effectiveAt && (
                        <span className={styles.versionDate}>
                          Effective {formatLegalDate(v.effectiveAt)}
                        </span>
                      )}
                    </span>
                    {v.changeSummary && (
                      <span className={styles.versionSummary}>{v.changeSummary}</span>
                    )}
                  </Link>
                </li>
              ))}
          </ul>
        </section>
      )}
    </StaticDocLayout>
  );
}

LegalDocumentPage.propTypes = {
  documentType: PropTypes.oneOf([
    'TERMS_OF_SERVICE',
    'PRIVACY_POLICY',
    'COOKIE_POLICY',
    'COMMUNITY_GUIDELINES',
  ]).isRequired,
  badge: PropTypes.string,
  fallbackTitle: PropTypes.string.isRequired,
  children: PropTypes.node,
};
