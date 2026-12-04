/** @vitest-environment jsdom */
import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest';
import { render, cleanup, fireEvent, waitFor, screen, act } from '@testing-library/react';
import { MemoryRouter, Routes, Route } from 'react-router-dom';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';

const showToast = vi.fn();
const auth = {
  currentUser: {
    id: 'u1',
    username: 'asha',
    settings: { whoCanAddToGroups: 'following' },
  },
  updateSettings: vi.fn(),
  updateCurrentUser: vi.fn(),
  refreshCurrentUser: vi.fn(async () => null),
};

vi.mock('@shared/utils/toast', () => ({ showToast: (...a) => showToast(...a) }));
vi.mock('@shared/context/AuthContext', () => ({ useAuth: () => auth }));
vi.mock('@shared/lib/clearCachedData', () => ({ clearCachedData: async () => ({ ok: true }), estimateCacheUsage: async () => null }));
vi.mock('@shared/context/CookieConsentContext', () => ({ useCookieConsent: () => ({ openPreferences: vi.fn() }) }));
vi.mock('@shared/hooks/useProfileActionNeeded', () => ({ useProfileActionNeeded: () => ({ any: false }) }));
vi.mock('@shared/academics/useAcademicCatalog', () => ({ useAcademicCatalog: () => ({ courses: [], loading: false }) }));
vi.mock('@shared/api/apiClient', () => ({
  apiClient: { get: vi.fn(async () => null), post: vi.fn(async () => null) },
  getMediaUrl: (k) => k, normalizeDicebearUrl: (u) => u, deriveThumbnailKey: () => null,
}));
vi.mock('@shared/lib/supabase', () => ({ supabase: {}, isSupabaseConfigured: false }));
vi.mock('../panels/PushNotificationsSettings', () => ({ default: () => null }));
vi.mock('../panels/SettingsHelpPanel', () => ({ default: () => null }));

const { default: SettingsRoute } = await import('../pages/SettingsRoute');

const field = (name) => screen.getByRole('button', { name: new RegExp(`^${name}`) });
const pick = async (name, option) => {
  fireEvent.click(field(name));
  fireEvent.click(await screen.findByRole('option', { name: option }));
};

describe('Who can contact me', () => {
  /** Each save waits here until the test answers it. */
  let answers;
  const answer = (ok) => act(async () => { answers.shift()(ok); });

  beforeEach(() => {
    answers = [];
    showToast.mockReset();
    auth.updateSettings.mockReset();
    auth.updateSettings.mockImplementation(() => new Promise((r) => { answers.push(r); }));
    render(
      <QueryClientProvider client={new QueryClient()}>
        <MemoryRouter initialEntries={['/settings/contact']}>
          <Routes><Route path="/settings/:panel" element={<SettingsRoute />} /></Routes>
        </MemoryRouter>
      </QueryClientProvider>,
    );
  });
  afterEach(cleanup);

  it('shows every current choice at once, Everyone when none was made', () => {
    expect(field('Add me to groups').textContent).toBe('People I follow');
    expect(field('Invite me to activities').textContent).toBe('Everyone');
  });

  it('changes at once, and quick taps end on the last choice', async () => {
    await pick('Add me to groups', 'Everyone');
    expect(field('Add me to groups').textContent).toBe('Everyone');
    await pick('Add me to groups', 'People I follow');
    await pick('Add me to groups', 'No one');
    await pick('Invite me to activities', 'No one');

    // One request at a time, then only what was chosen last.
    expect(auth.updateSettings.mock.calls).toEqual([[{ whoCanAddToGroups: 'everyone' }]]);
    await answer(true);
    expect(auth.updateSettings.mock.calls[1]).toEqual([{ whoCanAddToGroups: 'nobody', whoCanInviteToActivities: 'nobody' }]);
    await answer(true);
    expect(auth.updateSettings).toHaveBeenCalledTimes(2);
    expect(field('Add me to groups').textContent).toBe('No one');
  });

  it('goes back and says so when the save fails', async () => {
    await pick('Add me to groups', 'No one');
    await answer(false);
    await waitFor(() => expect(field('Add me to groups').textContent).toBe('People I follow'));
    expect(showToast).toHaveBeenCalledTimes(1);
  });

  it('a failed save leaves a newer choice alone', async () => {
    await pick('Add me to groups', 'Everyone');
    await pick('Add me to groups', 'No one');
    await answer(false);
    expect(field('Add me to groups').textContent).toBe('No one');
    expect(showToast).not.toHaveBeenCalled();
    await answer(true);
  });

  it('shows a change made on another device when looked at again', async () => {
    await pick('Add me to groups', 'No one');
    await answer(true);
    const settings = auth.currentUser.settings;
    auth.refreshCurrentUser.mockImplementationOnce(async () => {
      auth.currentUser.settings = { whoCanAddToGroups: 'everyone' };
      return auth.currentUser;
    });
    await act(async () => { window.dispatchEvent(new Event('focus')); });
    expect(field('Add me to groups').textContent).toBe('Everyone');
    auth.currentUser.settings = settings;
  });

  it('a choice made while reading the account again is kept', async () => {
    let finish;
    auth.refreshCurrentUser.mockImplementationOnce(() => new Promise((r) => { finish = r; }));
    await act(async () => { window.dispatchEvent(new Event('focus')); });
    await pick('Add me to groups', 'No one');
    await answer(true);
    await act(async () => finish(auth.currentUser));
    expect(field('Add me to groups').textContent).toBe('No one');
  });

  it('works from the keyboard', async () => {
    fireEvent.click(field('Invite me to activities'));
    const current = await screen.findByRole('option', { name: 'Everyone' });
    await waitFor(() => expect(document.activeElement).toBe(current));
    fireEvent.keyDown(current, { key: 'ArrowDown' });
    expect(document.activeElement.textContent).toBe('People I follow');
    fireEvent.keyDown(document.activeElement, { key: 'Escape' });
    expect(document.activeElement).toBe(field('Invite me to activities'));
    expect(screen.queryByRole('option')).toBeNull();
  });
});
