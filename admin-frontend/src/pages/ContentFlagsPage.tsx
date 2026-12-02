import React, { useCallback, useEffect, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { apiRequest } from '../api/apiClient';
import { AlertCircle, AlertTriangle, CheckCircle, Eye, EyeOff, FileText, RefreshCw, Shield, ShieldAlert, ShieldCheck, X } from '../components/icons';
import { Dropdown } from '../components/Dropdown';
import { Pagination } from '../components/Pagination';
import { LoadingState } from '../components/LoadingState';
import { useConfirm } from '../components/ConfirmProvider';
import UserAvatar from '../components/UserAvatar';
import { formatEnumLabel } from '../utils/formatEnumLabel';
import { formatDateTime } from './legal/legalFormat';
import './moderation.css';

/**
 * Findings of automated content moderation (in-house rules, OpenAI, Azure).
 * Nothing here was decided by a person yet: every action is a reviewer's
 * call, sent to /admin/content-flags/:id/decision and audited.
 */

type Decision = 'REMOVED' | 'RESTORED' | 'WARNED' | 'SUSPENDED' | 'DISMISSED';

interface FlagAuthor { id: string; username: string; displayName: string; avatar: string | null; accountStatus: string }
export interface FlagRow {
  id: string; targetType: string; targetId: string | null; mediaId: string | null; field: string;
  source: string; model: string | null; scores: Record<string, number>; topCategory: string; severity: string;
  autoAction: 'NONE' | 'HIDDEN' | 'BLOCKED'; excerpt: string | null; status: 'OPEN' | 'ACTIONED' | 'DISMISSED';
  decision: Decision | null; decisionNote: string | null; reviewedAt: string | null; createdAt: string;
  reviewedBy: { id: string; email: string } | null; author: FlagAuthor | null; authorHidden: boolean;
}
type Preview =
  | { exists: false }
  | ({ exists: true; removed?: boolean } & Record<string, unknown>);
interface FlagDetail extends FlagRow {
  details: { evidence?: string[]; failures?: string[]; mode?: string; selfHarm?: boolean; sources?: Array<{ source: string; model: string }> } | null;
  target: Preview | null;
  image: { url: string | null; mimeType: string | null } | null;
  authorHistory: { flags: number; openFlags: number; decisions: Record<string, number>; reportsAgainstProfile: number } | null;
  reports: Array<{ id: string; reason: string; description: string | null; status: string; priority: string; createdAt: string }>;
  otherFlagsOnTarget: number;
}
interface FlagStats { open: number; byStatus: Record<string, number>; openBySeverity: Record<string, number>; openByTargetType: Record<string, number> }

const STATUSES = [{ id: 'OPEN', label: 'Open' }, { id: 'ACTIONED', label: 'Actioned' }, { id: 'DISMISSED', label: 'Dismissed' }, { id: '', label: 'All flags' }];
const TARGETS = ['POST', 'COMMENT', 'CONFESSION', 'COMMUNITY', 'PROFILE', 'CAMPUS_EVENT'];
const SEVERITIES = ['CRITICAL', 'HIGH', 'MEDIUM', 'LOW'];
const SOURCES = [{ id: 'RULES', label: 'Meetifyy rules' }, { id: 'OPENAI', label: 'OpenAI' }, { id: 'AZURE', label: 'Azure' }];
/** Shown blurred until a reviewer chooses to look. */
const SENSITIVE = new Set(['SEXUAL', 'SEXUAL_MINORS', 'VIOLENCE', 'SELF_HARM']);
const FLAG_QUERY_KEYS = [['adminContentFlags'], ['adminContentFlagStats'], ['adminContentFlag']];

const targetLabel = (type: string) => (type === 'CAMPUS_EVENT' ? 'Campus event' : formatEnumLabel(type));
const sourceLabel = (source: string) => SOURCES.find((s) => s.id === source)?.label ?? source;
const decisionLabel: Record<Decision, string> = { REMOVED: 'Removed', RESTORED: 'Restored', WARNED: 'Author warned', SUSPENDED: 'Author suspended', DISMISSED: 'Dismissed' };

const Pill: React.FC<{ kind: 'priority' | 'status'; value: string; label?: string }> = ({ kind, value, label }) => (
  <span className={`moderation-pill ${kind}-${value.toLowerCase()}`}>{label ?? formatEnumLabel(value)}</span>
);
const ErrorRow: React.FC<{ message: string; retry?: () => void }> = ({ message, retry }) => (
  <div className="moderation-error" role="alert"><AlertCircle size={18} aria-hidden="true" /><span>{message}</span>{retry && <button className="btn-secondary" onClick={retry}><RefreshCw size={16} />Try again</button>}</div>
);

/** The automatic action, in words a reviewer can act on. */
const AutoActionNote: React.FC<{ flag: FlagRow }> = ({ flag }) => {
  if (flag.autoAction === 'NONE') return null;
  const text = flag.autoAction === 'HIDDEN'
    ? 'Hidden automatically until reviewed. Dismiss or Restore brings it back.'
    : flag.targetId
      ? 'Taken down automatically. Restore brings it back if this is a mistake.'
      : 'Refused before it was posted. Nothing was published.';
  return <p className="flag-auto-note" role="note"><ShieldAlert size={16} aria-hidden="true" />{text}</p>;
};

const ScoreBars: React.FC<{ scores: Record<string, number> }> = ({ scores }) => {
  const rows = Object.entries(scores).filter(([, v]) => typeof v === 'number' && v >= 0.05).sort((a, b) => b[1] - a[1]);
  if (!rows.length) return <p className="moderation-muted">No category scored above 5%.</p>;
  return <dl className="flag-scores">{rows.map(([category, value]) => (
    <div key={category}><dt>{formatEnumLabel(category)}</dt><dd><span className="flag-score-track"><span className={`flag-score-fill${value >= 0.8 ? ' is-high' : value >= 0.5 ? ' is-mid' : ''}`} style={{ width: `${Math.round(value * 100)}%` }} /></span><span className="flag-score-value">{Math.round(value * 100)}%</span></dd></div>
  ))}</dl>;
};

/** An image that stays blurred, for sensitive categories, until clicked. */
const ReviewImage: React.FC<{ url: string | null; sensitive: boolean; alt: string }> = ({ url, sensitive, alt }) => {
  const [revealed, setRevealed] = useState(!sensitive);
  if (!url) return <p className="moderation-muted">The image is no longer available.</p>;
  return <div className={`flag-image${revealed ? '' : ' is-blurred'}`}>
    <img src={url} alt={alt} referrerPolicy="no-referrer" />
    {!revealed && <button type="button" className="btn-secondary flag-image-reveal" onClick={() => setRevealed(true)}><Eye size={16} aria-hidden="true" />Show image</button>}
    {revealed && sensitive && <button type="button" className="btn-secondary flag-image-reveal is-small" onClick={() => setRevealed(false)}><EyeOff size={16} aria-hidden="true" />Blur</button>}
  </div>;
};

const str = (value: unknown): string | null => (typeof value === 'string' && value ? value : null);

/** The content as it is now, which may differ from the excerpt checked. */
const TargetPreview: React.FC<{ flag: FlagDetail; sensitive: boolean }> = ({ flag, sensitive }) => {
  const target = flag.target;
  if (!flag.targetId) return <p className="moderation-muted">This was refused before it was posted. Only the checked text below was kept.</p>;
  if (!target || !target.exists) return <p className="moderation-muted">The content no longer exists.</p>;
  const lines = ['name', 'title', 'displayName', 'username', 'text', 'description', 'bio', 'hostedBy', 'venue']
    .map((key) => [key, str(target[key])] as const).filter((entry): entry is readonly [string, string] => entry[1] !== null);
  const media = Array.isArray(target.media) ? (target.media as Array<{ id: string; url: string | null; mimeType: string | null }>) : [];
  const images = [str(target.avatarUrl), str(target.coverUrl), str(target.posterUrl)].filter((u): u is string => u !== null);
  return <div className="flag-target">
    {target.removed === true && <p className="flag-auto-note" role="note"><EyeOff size={16} aria-hidden="true" />Not visible in the app right now{str(target.status) ? ` (${formatEnumLabel(str(target.status))})` : ''}.</p>}
    {flag.targetType === 'CONFESSION' && <p className="moderation-field-caption">Posted anonymously{str(target.handle) ? <> as <strong>{str(target.handle)}</strong></> : null}. The author can be revealed from a user report, with a reason, which is audited.</p>}
    {lines.map(([key, value]) => <div key={key} className="flag-target-line"><span className="moderation-field-caption">{formatEnumLabel(key === 'displayName' ? 'display_name' : key)}</span><p className="moderation-content-text">{value}</p></div>)}
    {media.filter((m) => m.mimeType?.startsWith('image/') !== false).map((m) => <ReviewImage key={m.id} url={m.url} sensitive={sensitive} alt="Attached image" />)}
    {images.map((url) => <ReviewImage key={url} url={url} sensitive={sensitive} alt="Profile, community or event image" />)}
  </div>;
};

const FlagReview: React.FC<{ flag: FlagDetail; onClose: () => void }> = ({ flag, onClose }) => {
  const confirm = useConfirm();
  const queryClient = useQueryClient();
  const [note, setNote] = useState('');
  const [noteToAuthor, setNoteToAuthor] = useState('');
  const [alsoRemove, setAlsoRemove] = useState(false);
  const [purgeMedia, setPurgeMedia] = useState(false);
  const decide = useMutation({
    mutationFn: (decision: Decision) => apiRequest<FlagDetail>(`/admin/content-flags/${flag.id}/decision`, {
      method: 'POST',
      body: JSON.stringify({
        decision,
        ...(note.trim() ? { note: note.trim() } : {}),
        ...(noteToAuthor.trim() ? { noteToAuthor: noteToAuthor.trim() } : {}),
        ...(decision === 'REMOVED' && purgeMedia ? { purgeMedia: true } : {}),
        ...((decision === 'WARNED' || decision === 'SUSPENDED') && alsoRemove ? { alsoRemove: true } : {}),
      }),
    }),
    onSuccess: () => {
      for (const queryKey of FLAG_QUERY_KEYS) queryClient.invalidateQueries({ queryKey });
      queryClient.invalidateQueries({ queryKey: ['adminReports'] });
      queryClient.invalidateQueries({ queryKey: ['dashboardStats'] });
      onClose();
    },
    // Shown in the confirmation and the dialog; no second, global toast.
    onError: () => {},
  });

  const open = flag.status === 'OPEN';
  const hasTarget = flag.targetId !== null;
  const hasAuthor = flag.author !== null || flag.authorHidden;
  const removable = open && hasTarget;
  // Offered whenever the content is down now; the server refuses what it
  // cannot bring back (an author's own deletion, a cleared image).
  const restorable = hasTarget && flag.decision !== 'RESTORED' && flag.target?.exists === true && flag.target.removed === true;
  const hasImages = Boolean(flag.mediaId) || ['avatar', 'cover', 'poster', 'media'].includes(flag.field) || flag.targetType === 'POST';
  const sensitive = SENSITIVE.has(flag.topCategory);
  const noun = targetLabel(flag.targetType).toLowerCase();

  const ask = (decision: Decision) => {
    const copy: Record<Decision, { title: string; description: string; consequences: string[]; label: string; severity: 'critical' | 'high' | 'moderate' }> = {
      REMOVED: {
        title: `Remove this ${noun}?`, label: 'Remove content', severity: 'high',
        description: 'It disappears from the app and the author is told why.',
        consequences: [
          flag.targetType === 'PROFILE' || ['avatar', 'cover', 'poster'].includes(flag.field)
            ? 'Profile text and images are cleared for good; the author can set them again.'
            : 'It can be restored later from this flag.',
          ...(purgeMedia ? ['The image files are deleted permanently. A restore brings back the text only.'] : []),
          'Every open flag and user report on it is closed.',
        ],
      },
      RESTORED: { title: `Restore this ${noun}?`, label: 'Restore', severity: 'moderate', description: 'It becomes visible in the app again.', consequences: [] },
      WARNED: {
        title: 'Warn the author?', label: 'Send warning', severity: 'moderate',
        description: 'The author gets an in-app notice from Meetifyy.',
        consequences: [alsoRemove ? `The ${noun} is also removed; the notice says so.` : `The ${noun} stays up.`, ...(flag.authorHidden ? ['The author stays anonymous to you.'] : [])],
      },
      SUSPENDED: {
        title: 'Suspend the author?', label: 'Suspend account', severity: 'critical',
        description: 'They are signed out and cannot use Meetifyy until an admin lifts the suspension.',
        consequences: [alsoRemove ? `The ${noun} is also removed.` : `The ${noun} stays up unless you also remove it.`, 'They can appeal the suspension.'],
      },
      DISMISSED: {
        title: 'Dismiss as a false positive?', label: 'Dismiss', severity: 'moderate',
        description: 'Nothing happens to the content or the author.',
        consequences: [...(flag.autoAction !== 'NONE' && hasTarget ? ['What was hidden or taken down automatically is put back.'] : []), 'Open user reports on it are closed as dismissed.', 'Dismissals are counted to tune the thresholds.'],
      },
    };
    const c = copy[decision];
    confirm({ title: c.title, description: c.description, consequences: c.consequences, severity: c.severity, confirmLabel: c.label, onConfirm: () => decide.mutateAsync(decision) });
  };

  return <>
    <div className="admin-dialog-body moderation-review-body">
      <section className="moderation-report-content" aria-labelledby="flag-content-title">
        <div className="moderation-report-tags"><span className="moderation-target">{targetLabel(flag.targetType)}</span><Pill kind="priority" value={flag.severity} /><Pill kind="status" value={flag.status === 'OPEN' ? 'pending' : flag.status === 'DISMISSED' ? 'rejected' : 'resolved'} label={formatEnumLabel(flag.status)} /></div>
        <p className="moderation-field-caption">Flagged for</p><h4 className="moderation-report-reason">{formatEnumLabel(flag.topCategory)}</h4>
        <AutoActionNote flag={flag} />
        {flag.details?.selfHarm && <p className="flag-auto-note is-care" role="note"><AlertTriangle size={16} aria-hidden="true" />Possible self-harm. Never removed automatically: consider reaching out rather than acting on the content.</p>}
        <div className="moderation-content-preview"><h4 id="flag-content-title"><FileText size={17} aria-hidden="true" />What was checked <small className="moderation-muted">({flag.field.split('+').map(formatEnumLabel).join(', ')})</small></h4>
          {flag.excerpt ? <p className="moderation-content-text">{flag.excerpt}</p> : !flag.image && <p className="moderation-muted">An image; see below.</p>}
          {flag.image && <ReviewImage url={flag.image.url} sensitive={sensitive} alt="Flagged image" />}
        </div>
        <div className="moderation-content-preview"><h4>As it is now</h4><TargetPreview flag={flag} sensitive={sensitive} /></div>
        <div className="moderation-content-preview"><h4>Scores</h4><ScoreBars scores={flag.scores} />
          <p className="moderation-field-help">{sourceLabel(flag.source)}{flag.model ? ` · ${flag.model}` : ''}{flag.details?.mode ? ` · ${flag.details.mode} mode` : ''}{flag.details?.evidence?.length ? ` · matched ${flag.details.evidence.join(', ')}` : ''}</p>
          {flag.details?.failures?.length ? <p className="moderation-field-help">Unavailable during the check: {flag.details.failures.join('; ')}</p> : null}
        </div>
      </section>
      <section className="moderation-review-details" aria-labelledby="flag-decision-title">
        <div className="moderation-reporter-detail"><span className="moderation-field-caption">Author</span>
          {flag.authorHidden ? <p className="moderation-muted">Anonymous (confession). Hidden here.</p>
            : flag.author ? <div className="moderation-person"><UserAvatar user={flag.author} size={36} /><div><strong>{flag.author.displayName || flag.author.username}</strong><span>@{flag.author.username}</span>{flag.author.accountStatus !== 'ACTIVE' && <span>{formatEnumLabel(flag.author.accountStatus)}</span>}</div></div>
              : <p className="moderation-muted">No author on record.</p>}
          {flag.authorHistory && <dl className="moderation-case-meta"><div><dt>Flags</dt><dd>{flag.authorHistory.flags} ({flag.authorHistory.openFlags} open)</dd></div><div><dt>Removed before</dt><dd>{flag.authorHistory.decisions.REMOVED ?? 0}</dd></div><div><dt>Profile reports</dt><dd>{flag.authorHistory.reportsAgainstProfile}</dd></div></dl>}
          <dl className="moderation-case-meta"><div><dt>Flagged</dt><dd>{formatDateTime(flag.createdAt)}</dd></div>{flag.otherFlagsOnTarget > 0 && <div><dt>Other flags</dt><dd>{flag.otherFlagsOnTarget}</dd></div>}<div><dt>Flag ID</dt><dd>{flag.id}</dd></div></dl>
        </div>
        {flag.reports.length > 0 && <div className="moderation-description"><h5>User reports on this ({flag.reports.length})</h5><ul className="flag-report-list">{flag.reports.map((r) => <li key={r.id}><strong>{formatEnumLabel(r.reason)}</strong> · {formatEnumLabel(r.status)}{r.description ? <> · <span>{r.description}</span></> : null}</li>)}</ul></div>}
        {!open && <div className="moderation-description" role="status"><h5>Decision</h5><p>{flag.decision ? decisionLabel[flag.decision] : formatEnumLabel(flag.status)}{flag.reviewedBy ? ` by ${flag.reviewedBy.email}` : ''}{flag.reviewedAt ? `, ${formatDateTime(flag.reviewedAt)}` : ''}</p>{flag.decisionNote && <p>{flag.decisionNote}</p>}</div>}
        <h4 id="flag-decision-title">{open ? 'Decision' : 'Undo'}</h4>
        <div className="moderation-review-field"><label htmlFor="flag-note">Internal note <small>{note.length}/1,000</small></label><textarea id="flag-note" value={note} onChange={(e) => setNote(e.target.value)} maxLength={1000} rows={2} className="input-control" placeholder="Why, for the moderation team and the audit log" disabled={decide.isPending} /></div>
        {open && hasAuthor && <div className="moderation-review-field"><label htmlFor="flag-note-to-author">Message to the author <small>{noteToAuthor.length}/500</small></label><textarea id="flag-note-to-author" value={noteToAuthor} onChange={(e) => setNoteToAuthor(e.target.value)} maxLength={500} rows={2} className="input-control" placeholder="Optional. Shown in the removal or warning notice." disabled={decide.isPending} /></div>}
        {open && hasTarget && hasAuthor && <label className="flag-checkbox"><input type="checkbox" checked={alsoRemove} onChange={(e) => setAlsoRemove(e.target.checked)} disabled={decide.isPending} />Also remove the content when warning or suspending</label>}
        {removable && hasImages && <label className="flag-checkbox is-danger"><input type="checkbox" checked={purgeMedia} onChange={(e) => setPurgeMedia(e.target.checked)} disabled={decide.isPending} />When removing, also delete the image files (cannot be undone)</label>}
        {decide.isError && <ErrorRow message={(decide.error as Error).message || 'The decision could not be saved.'} />}
      </section>
    </div>
    <div className="modal-actions moderation-review-actions flag-actions">
      <button onClick={onClose} className="btn-secondary" disabled={decide.isPending}>Close</button>
      {open && <button onClick={() => ask('DISMISSED')} className="btn-secondary moderation-dismiss" disabled={decide.isPending}>Dismiss</button>}
      {restorable && <button onClick={() => ask('RESTORED')} className="btn-secondary" disabled={decide.isPending}>Restore</button>}
      {open && hasAuthor && <button onClick={() => ask('WARNED')} className="btn-secondary" disabled={decide.isPending}>Warn author</button>}
      {open && hasAuthor && <button onClick={() => ask('SUSPENDED')} className="btn-secondary flag-danger" disabled={decide.isPending}>Suspend author</button>}
      {removable && <button onClick={() => ask('REMOVED')} className="btn-primary flag-danger" disabled={decide.isPending}>Remove content</button>}
    </div>
  </>;
};

const FlagDialog: React.FC<{ flagId: string; onClose: () => void }> = ({ flagId, onClose }) => {
  const dialogRef = useRef<HTMLDivElement>(null);
  const { data, isLoading, error, refetch } = useQuery<FlagDetail>({
    queryKey: ['adminContentFlag', flagId], queryFn: () => apiRequest(`/admin/content-flags/${flagId}`),
    // Signed image URLs expire in minutes: never show a cached detail.
    gcTime: 0, staleTime: Infinity, refetchOnWindowFocus: false,
  });
  useEffect(() => {
    const previousFocus = document.activeElement as HTMLElement | null;
    const dialog = dialogRef.current;
    dialog?.querySelector<HTMLElement>('.dialog-close')?.focus({ preventScroll: true });
    const keydown = (event: KeyboardEvent) => {
      if (document.querySelector('[role="alertdialog"]')) return;
      if (event.key === 'Escape') { event.preventDefault(); onClose(); }
      if (event.key !== 'Tab' || !dialog) return;
      const controls = Array.from(dialog.querySelectorAll<HTMLElement>('button:not(:disabled), textarea:not(:disabled), input:not(:disabled), [tabindex="0"]'));
      const first = controls[0]; const last = controls.at(-1);
      if (event.shiftKey && document.activeElement === first) { event.preventDefault(); last?.focus(); }
      else if (!event.shiftKey && document.activeElement === last) { event.preventDefault(); first?.focus(); }
    };
    document.addEventListener('keydown', keydown);
    return () => { document.removeEventListener('keydown', keydown); if (previousFocus?.isConnected) previousFocus.focus({ preventScroll: true }); };
  }, [onClose]);
  return createPortal(<div className="modal-backdrop" onClick={onClose}>
    <div ref={dialogRef} className="modal-content dialog-form admin-dialog-layout moderation-review-modal" role="dialog" aria-modal="true" aria-labelledby="flag-review-title" onClick={(e) => e.stopPropagation()}>
      <div className="dialog-header"><div><h3 id="flag-review-title">Review flagged content</h3><p className="moderation-dialog-reference">Flag #{flagId.slice(0, 8)}</p></div><button onClick={onClose} className="dialog-close" aria-label="Close flag review"><X size={18} /></button></div>
      {isLoading ? <div className="admin-dialog-body"><LoadingState label="Loading flag…" compact /></div>
        : error || !data ? <div className="admin-dialog-body"><ErrorRow message={(error as Error | null)?.message || 'Could not load this flag.'} retry={() => refetch()} /></div>
          : <FlagReview flag={data} onClose={onClose} />}
    </div>
  </div>, document.body);
};

export const ContentFlagsPage: React.FC = () => {
  const confirm = useConfirm();
  const queryClient = useQueryClient();
  const [status, setStatus] = useState('OPEN');
  const [severity, setSeverity] = useState('');
  const [targetType, setTargetType] = useState('');
  const [source, setSource] = useState('');
  const [page, setPage] = useState(1);
  const [selected, setSelected] = useState<Set<string>>(new Set());
  const [reviewing, setReviewing] = useState<string | null>(null);
  const closeReview = useCallback(() => setReviewing(null), []);
  useEffect(() => { setPage(1); setSelected(new Set()); }, [status, severity, targetType, source]);

  const { data, isLoading, isFetching, error, refetch } = useQuery<{ data: FlagRow[]; meta: { total: number; totalPages: number } }>({
    queryKey: ['adminContentFlags', status, severity, targetType, source, page],
    queryFn: () => apiRequest(`/admin/content-flags?${new URLSearchParams({ status, severity, targetType, source, page: String(page) })}`),
    refetchInterval: 30_000,
  });
  const { data: stats, isLoading: statsLoading, error: statsError, refetch: refetchStats } = useQuery<FlagStats>({
    queryKey: ['adminContentFlagStats'], queryFn: () => apiRequest('/admin/content-flags/stats'), refetchInterval: 30_000,
  });
  useEffect(() => { if (data?.meta?.totalPages !== undefined && page > Math.max(1, data.meta.totalPages)) setPage(Math.max(1, data.meta.totalPages)); }, [data?.meta?.totalPages, page]);
  const flags = data?.data ?? [];

  const bulk = useMutation({
    mutationFn: (decision: 'DISMISSED' | 'REMOVED') => apiRequest<{ succeeded: number; failed: number; results: Array<{ id: string; ok: boolean; error?: string }> }>('/admin/content-flags/bulk', { method: 'POST', body: JSON.stringify({ ids: [...selected], decision }) }),
    onSuccess: (result) => {
      for (const queryKey of FLAG_QUERY_KEYS) queryClient.invalidateQueries({ queryKey });
      queryClient.invalidateQueries({ queryKey: ['adminReports'] });
      // Keep the ones that failed selected, so the reviewer can see and retry them.
      setSelected(new Set(result.results.filter((r) => !r.ok).map((r) => r.id)));
    },
    // Shown in the confirmation and the dialog; no second, global toast.
    onError: () => {},
  });
  const askBulk = (decision: 'DISMISSED' | 'REMOVED') => confirm({
    title: decision === 'DISMISSED' ? `Dismiss ${selected.size} flags?` : `Remove ${selected.size} items?`,
    description: decision === 'DISMISSED' ? 'Each is closed as a false positive. Anything hidden automatically is put back.' : 'Each item is taken down and its author told why.',
    consequences: ['Open user reports on the same content are closed too.', ...(decision === 'REMOVED' ? ['Flags blocked before posting cannot be removed and are skipped.'] : [])],
    severity: decision === 'REMOVED' ? 'high' : 'moderate', confirmLabel: decision === 'DISMISSED' ? 'Dismiss all' : 'Remove all',
    onConfirm: () => bulk.mutateAsync(decision),
  });
  const toggle = (id: string) => setSelected((prev) => { const next = new Set(prev); if (next.has(id)) next.delete(id); else next.add(id); return next; });
  const allOnPage = flags.length > 0 && flags.every((f) => selected.has(f.id));

  return <div className="admin-page moderation-page">
    <div className="page-header"><div><h2 className="page-title">Flagged content</h2><p className="page-subtitle">What automated checks found. Nothing is final until someone here decides.</p></div></div>
    <div className="moderation-summary" aria-label="Open flags by severity">{[
      { key: 'open', label: 'Open flags', tone: 'blue', icon: Shield, value: stats?.open },
      { key: 'CRITICAL', label: 'Critical', tone: 'peach', icon: AlertTriangle, value: stats?.openBySeverity.CRITICAL ?? 0 },
      { key: 'HIGH', label: 'High', tone: 'violet', icon: ShieldAlert, value: stats?.openBySeverity.HIGH ?? 0 },
      { key: 'DISMISSED', label: 'Dismissed (all time)', tone: 'green', icon: CheckCircle, value: stats?.byStatus.DISMISSED ?? 0 },
    ].map(({ key, label, tone, icon: Icon, value }) => <dl key={key} className={`moderation-stat tone-${tone}`}><dt><span>{label}</span><Icon size={20} aria-hidden="true" /></dt><dd>{statsLoading ? '…' : !stats ? '—' : (value ?? 0).toLocaleString()}</dd></dl>)}</div>
    {statsError && <ErrorRow message="Flag totals are unavailable." retry={() => refetchStats()} />}
    <div className="moderation-queue-heading"><h3>Flags</h3><span role="status">{isFetching ? 'Updating…' : !data ? 'Flag list unavailable' : `${data.meta.total.toLocaleString()} matching flags`}</span></div>
    <div className="moderation-status-tabs" aria-label="Filter flags by status">{STATUSES.map((s) => <button key={s.id} onClick={() => setStatus(s.id)} aria-pressed={status === s.id}>{s.label}</button>)}</div>
    <div className="moderation-toolbar flag-toolbar">
      <div className="moderation-status-filter"><Dropdown aria-label="Filter flags by status" value={status} onChange={(e) => setStatus(e.target.value)}>{STATUSES.map((s) => <option key={s.id} value={s.id}>{s.label}</option>)}</Dropdown></div>
      <div><Dropdown aria-label="Filter flags by severity" value={severity} onChange={(e) => setSeverity(e.target.value)}><option value="">All severities</option>{SEVERITIES.map((s) => <option key={s} value={s}>{formatEnumLabel(s)}</option>)}</Dropdown></div>
      <div><Dropdown aria-label="Filter flags by content type" value={targetType} onChange={(e) => setTargetType(e.target.value)}><option value="">All content</option>{TARGETS.map((t) => <option key={t} value={t}>{targetLabel(t)}</option>)}</Dropdown></div>
      <div><Dropdown aria-label="Filter flags by source" value={source} onChange={(e) => setSource(e.target.value)}><option value="">All sources</option>{SOURCES.map((s) => <option key={s.id} value={s.id}>{s.label}</option>)}</Dropdown></div>
    </div>
    {status === 'OPEN' && selected.size > 0 && <div className="flag-bulk-bar" role="region" aria-label="Bulk actions"><span>{selected.size} selected</span><button className="btn-secondary" onClick={() => setSelected(new Set())} disabled={bulk.isPending}>Clear</button><button className="btn-secondary" onClick={() => askBulk('DISMISSED')} disabled={bulk.isPending}>Dismiss selected</button><button className="btn-primary flag-danger" onClick={() => askBulk('REMOVED')} disabled={bulk.isPending}>Remove selected</button></div>}
    {bulk.data && bulk.data.failed > 0 && <ErrorRow message={`${bulk.data.failed} could not be changed: ${bulk.data.results.filter((r) => !r.ok).map((r) => r.error).filter(Boolean).slice(0, 2).join('; ')}`} />}
    {error && <ErrorRow message={(error as Error).message || 'Could not load flags.'} retry={() => refetch()} />}
    <div className="moderation-list-panel" aria-busy={isFetching}>
      {isLoading ? <LoadingState label="Loading flags…" /> : !flags.length ? <div className="moderation-empty"><ShieldCheck size={30} aria-hidden="true" /><h4>{error ? 'Flags unavailable' : 'Nothing flagged'}</h4><p>{error ? 'Try loading the queue again.' : 'No flags match the selected filters.'}</p></div> : <table className="moderation-table flag-table" aria-label="Flagged content">
        <thead><tr>{status === 'OPEN' && <th className="flag-select"><input type="checkbox" aria-label="Select every flag on this page" checked={allOnPage} onChange={() => setSelected(allOnPage ? new Set() : new Set(flags.map((f) => f.id)))} /></th>}<th>Content</th><th>Category</th><th>Author</th><th>Severity</th><th>Flagged</th><th>Review</th></tr></thead>
        <tbody>{flags.map((flag) => <tr key={flag.id}>
          {status === 'OPEN' && <td className="flag-select"><input type="checkbox" aria-label={`Select flag ${flag.id}`} checked={selected.has(flag.id)} onChange={() => toggle(flag.id)} /></td>}
          <td className="flag-cell-content"><div className="moderation-report-reference"><span className="moderation-target">{targetLabel(flag.targetType)}</span>{flag.autoAction !== 'NONE' && <span className="moderation-pill priority-critical">{flag.autoAction === 'HIDDEN' ? 'Hidden' : 'Blocked'}</span>}{flag.decision && <span className="moderation-pill">{decisionLabel[flag.decision]}</span>}</div><p className="flag-excerpt">{flag.excerpt ?? (flag.mediaId || ['avatar', 'cover', 'poster', 'media'].includes(flag.field) ? 'Image' : '—')}</p></td>
          <td><strong>{formatEnumLabel(flag.topCategory)}</strong><div className="moderation-muted">{sourceLabel(flag.source)}</div></td>
          <td>{flag.authorHidden ? <span className="moderation-muted">Anonymous</span> : flag.author ? <div className="moderation-person"><UserAvatar user={flag.author} size={28} /><div><strong>{flag.author.displayName || flag.author.username}</strong><span>@{flag.author.username}</span></div></div> : <span className="moderation-muted">—</span>}</td>
          <td><Pill kind="priority" value={flag.severity} /></td>
          <td><time dateTime={flag.createdAt}>{formatDateTime(flag.createdAt)}</time></td>
          <td><button className="moderation-review-button" onClick={() => setReviewing(flag.id)} aria-label={`Review flag ${flag.id}`}><Eye size={17} aria-hidden="true" /><span>Review</span></button></td>
        </tr>)}</tbody>
      </table>}
      <Pagination page={page} totalPages={data?.meta?.totalPages} total={data?.meta?.total} onChange={setPage} label="flags" busy={isFetching} />
    </div>
    {reviewing && <FlagDialog flagId={reviewing} onClose={closeReview} />}
  </div>;
};
