// Run: node admin-frontend/tests/content-flags-page.test.mjs
import { before, after, afterEach, test } from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
import React, { act } from 'react';
import { createServer } from 'vite';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
const { JSDOM } = createRequire(new URL('../../frontend/package.json', import.meta.url))('jsdom');
const dom = new JSDOM('<!doctype html><html><body></body></html>', { url: 'http://localhost/content-flags' });
for (const name of ['window', 'document', 'HTMLElement', 'HTMLOptGroupElement', 'Event', 'KeyboardEvent', 'MouseEvent', 'Node']) globalThis[name] = dom.window[name];
globalThis.IS_REACT_ACT_ENVIRONMENT = true;
const { createRoot } = await import('react-dom/client');
const element = React.createElement;
let server, ContentFlagsPage, ConfirmProvider, root, host, client;
let calls, flag, decisionFails;

const baseFlag = () => ({
  id: 'flag-1', targetType: 'POST', targetId: 'post-1', mediaId: null, field: 'text', source: 'OPENAI', model: 'omni-moderation-latest',
  scores: { HATE: 0.92, HARASSMENT: 0.4, SPAM: 0.01 }, topCategory: 'HATE', severity: 'HIGH', autoAction: 'NONE',
  excerpt: '<b>hateful</b> text', status: 'OPEN', decision: null, decisionNote: null, reviewedAt: null, reviewedBy: null,
  createdAt: '2026-12-02T08:00:00Z', author: { id: 'user-1', username: 'author', displayName: 'An Author', avatar: null, accountStatus: 'ACTIVE' }, authorHidden: false,
});
function reset() {
  calls = []; decisionFails = false; flag = baseFlag();
}
reset();
const detail = () => ({
  ...flag, details: { evidence: ['term:example'], failures: [], mode: 'shadow', selfHarm: false },
  target: flag.targetType === 'CONFESSION'
    ? { exists: true, kind: 'confession', text: 'confession text', status: 'HIDDEN', removed: true, handle: 'ghost_7' }
    : { exists: true, kind: 'post', text: 'current text', removed: flag.decision === 'REMOVED', media: [] },
  image: null, authorHistory: flag.authorHidden ? null : { flags: 3, openFlags: 1, decisions: { REMOVED: 1 }, reportsAgainstProfile: 0 },
  reports: [{ id: 'r1', reason: 'HATE_SPEECH', description: 'please look', status: 'PENDING', priority: 'HIGH', createdAt: '2026-12-02T09:00:00Z' }],
  otherFlagsOnTarget: 0,
});
globalThis.__flagsApi = async (path, options = {}) => {
  calls.push({ path, method: options.method || 'GET', body: options.body });
  if (path === '/admin/content-flags/stats') return { open: 7, byStatus: { OPEN: 7, DISMISSED: 2 }, openBySeverity: { CRITICAL: 1, HIGH: 4 }, openByTargetType: {} };
  if (path.startsWith('/admin/content-flags?')) return { data: [flag], meta: { total: 1, totalPages: 1 } };
  if (path === '/admin/content-flags/bulk') return { succeeded: 1, failed: 0, results: [{ id: 'flag-1', ok: true }] };
  if (path === '/admin/content-flags/flag-1/decision') {
    if (decisionFails) throw new Error('The post no longer exists.');
    return detail();
  }
  if (path === '/admin/content-flags/flag-1') return detail();
  throw new Error(`Unexpected route: ${path}`);
};
const tick = async (ms = 30) => { await act(async () => { await new Promise((resolve) => setTimeout(resolve, ms)); }); };
const click = async (node) => { assert.ok(node); await act(async () => node.dispatchEvent(new MouseEvent('click', { bubbles: true }))); await tick(); };
const byText = (scope, text) => Array.from(scope.querySelectorAll('button')).find((node) => node.textContent.trim() === text);
const dialog = () => document.querySelector('[role="dialog"]');
const confirmation = () => document.querySelector('[role="alertdialog"]');
const writes = () => calls.filter(({ method }) => method !== 'GET');
async function input(node, value) {
  await act(async () => {
    Object.getOwnPropertyDescriptor(window.HTMLTextAreaElement.prototype, 'value').set.call(node, value);
    node.dispatchEvent(new Event('input', { bubbles: true }));
  });
}
async function render() {
  host = document.createElement('div'); document.body.append(host); root = createRoot(host);
  client = new QueryClient({ defaultOptions: { queries: { retry: false, gcTime: Infinity, staleTime: Infinity } } });
  await act(async () => root.render(element(QueryClientProvider, { client }, element(ConfirmProvider, null, element(ContentFlagsPage))))); await tick();
}
const openReview = async () => { await click(host.querySelector('.moderation-review-button')); await tick(); };

before(async () => {
  server = await createServer({ root: fileURLToPath(new URL('..', import.meta.url)), configFile: false, server: { middlewareMode: true, hmr: false, ws: false }, appType: 'custom', esbuild: { jsx: 'automatic' }, plugins: [{
    name: 'flags-fixture', enforce: 'pre',
    resolveId(source) { if (/\/api\/apiClient(?:\.ts)?$/.test(source)) return '\0flags-api'; },
    load(id) { if (id === '\0flags-api') return 'export const apiRequest = (...args) => globalThis.__flagsApi(...args); export const getMediaUrl = () => null;'; },
  }] });
  ({ ContentFlagsPage } = await server.ssrLoadModule('/src/pages/ContentFlagsPage.tsx'));
  ({ ConfirmProvider } = await server.ssrLoadModule('/src/components/ConfirmProvider.tsx'));
});
afterEach(async () => { if (root) await act(async () => root.unmount()); client?.clear(); host?.remove(); reset(); });
after(async () => { await server?.close(); dom.window.close(); delete globalThis.__flagsApi; });

test('lists open flags with server totals and readable labels', async () => {
  await render();
  assert.deepEqual(Array.from(host.querySelectorAll('.moderation-summary dd'), (n) => n.textContent), ['7', '1', '4', '2']);
  const table = host.querySelector('.flag-table').textContent;
  assert.match(table, /Hate/); assert.match(table, /OpenAI/); assert.match(table, /An Author/);
  assert.doesNotMatch(table, /HATE_SPEECH|OPENAI/);
  assert.ok(calls.some(({ path }) => path.includes('status=OPEN')));
  assert.equal(writes().length, 0);
});

test('the review escapes content and shows scores, evidence and linked reports', async () => {
  await render(); await openReview();
  const review = dialog();
  assert.equal(review.querySelector('b'), null);
  assert.match(review.textContent, /<b>hateful<\/b> text/);
  assert.match(review.textContent, /92%/); assert.doesNotMatch(review.textContent, /SPAM|Spam/);
  assert.match(review.textContent, /term:example/);
  assert.match(review.textContent, /User reports on this \(1\)/);
});

test('remove waits for confirmation and sends the notes', async () => {
  await render(); await openReview();
  await input(dialog().querySelector('#flag-note'), '  clear hate speech ');
  await input(dialog().querySelector('#flag-note-to-author'), 'Not allowed here.');
  await click(byText(dialog(), 'Remove content'));
  assert.equal(writes().length, 0);
  assert.match(confirmation().textContent, /Remove this post\?/);
  await click(byText(confirmation(), 'Remove content')); await tick();
  assert.deepEqual(writes().map(({ path, body }) => [path, JSON.parse(body)]), [['/admin/content-flags/flag-1/decision', { decision: 'REMOVED', note: 'clear hate speech', noteToAuthor: 'Not allowed here.' }]]);
  assert.equal(dialog(), null);
});

test('a failed decision keeps the confirmation with the error', async () => {
  decisionFails = true; await render(); await openReview();
  await click(byText(dialog(), 'Dismiss')); await click(byText(confirmation(), 'Dismiss'));
  assert.match(confirmation().textContent, /no longer exists/);
});

test('a confession flag never shows its author, and offers Restore for an automatic hide', async () => {
  flag = { ...baseFlag(), targetType: 'CONFESSION', autoAction: 'HIDDEN', author: null, authorHidden: true };
  await render();
  assert.match(host.querySelector('.flag-table').textContent, /Anonymous/);
  await openReview();
  assert.match(dialog().textContent, /Hidden automatically/);
  assert.match(dialog().textContent, /ghost_7/);
  assert.doesNotMatch(dialog().textContent, /An Author|@author/);
  assert.ok(byText(dialog(), 'Restore'));
  assert.ok(byText(dialog(), 'Warn author'));
});

test('a flag blocked before posting cannot be removed or restored', async () => {
  flag = { ...baseFlag(), targetId: null, autoAction: 'BLOCKED' };
  await render(); await openReview();
  assert.match(dialog().textContent, /Refused before it was posted/);
  assert.equal(byText(dialog(), 'Remove content'), undefined);
  assert.equal(byText(dialog(), 'Restore'), undefined);
  assert.ok(byText(dialog(), 'Suspend author'));
});

test('an open flag on visible content offers no Restore', async () => {
  await render(); await openReview();
  assert.equal(byText(dialog(), 'Restore'), undefined);
  assert.ok(byText(dialog(), 'Remove content'));
});

test('a decided removal can only be restored', async () => {
  flag = { ...baseFlag(), status: 'ACTIONED', decision: 'REMOVED', reviewedBy: { id: 'a', email: 'mod@example.test' } };
  await render(); await openReview();
  assert.match(dialog().textContent, /Removed by mod@example\.test/);
  assert.ok(byText(dialog(), 'Restore'));
  for (const label of ['Dismiss', 'Remove content', 'Warn author', 'Suspend author']) assert.equal(byText(dialog(), label), undefined, label);
});

test('bulk dismiss sends the selected ids after confirmation', async () => {
  await render();
  await act(async () => host.querySelector('input[aria-label="Select flag flag-1"]').dispatchEvent(new MouseEvent('click', { bubbles: true }))); await tick();
  assert.match(host.querySelector('.flag-bulk-bar').textContent, /1 selected/);
  await click(byText(host, 'Dismiss selected'));
  await click(byText(confirmation(), 'Dismiss all')); await tick();
  assert.deepEqual(writes().map(({ path, body }) => [path, JSON.parse(body)]), [['/admin/content-flags/bulk', { ids: ['flag-1'], decision: 'DISMISSED' }]]);
});
