/** @vitest-environment jsdom */
import { afterEach, beforeAll, beforeEach, describe, expect, it, vi } from 'vitest';
import { act, cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { MemoryRouter, useLocation } from 'react-router-dom';

const auth = vi.hoisted(() => ({ value: {} }));
const usersApi = vi.hoisted(() => ({ completeIntroduction: vi.fn(), saveIntroductionStep: vi.fn() }));
vi.mock('@shared/context/AuthContext', () => ({ useAuth: () => auth.value }));
vi.mock('@shared/api/apiClient', () => ({ usersApi }));
// The previews have their own tests; here only the flow matters.
vi.mock('../slides', () => ({
  SLIDES: [1, 2, 3, 4, 5].map((n) => ({ title: `Slide ${n}`, Preview: () => null, props: [] })),
}));

import IntroductionGate from '../IntroductionGate';
import { dueIntroduction } from '../introductionStatus';

/** The one slide on view: the others are there, beside it, and hidden. */
const slide = (name) => screen.getByRole('heading', { name });
const status = (over) => ({ version: 1, completedVersion: 0, step: 0, ...over });

describe('dueIntroduction', () => {
  it('asks every account that has not finished the current version', () => {
    expect(dueIntroduction({ introduction: status() })).toBe(1);
    expect(dueIntroduction({ introduction: status({ completedVersion: 1 }) })).toBe(0);
  });

  it('never asks for a version the server does not have yet', () => {
    expect(dueIntroduction({ introduction: status({ version: 0 }) })).toBe(0);
  });

  it('asks nobody when the server has no introduction, but does not trust a saved profile for that', () => {
    expect(dueIntroduction({ id: 'u' })).toBe(0);
    expect(dueIntroduction({ id: 'u' }, true)).toBe(1);
    expect(dueIntroduction(null, true)).toBe(0);
  });
});

describe('IntroductionGate', () => {
  const App = vi.fn(() => <p>the app</p>);
  const Where = () => <p data-testid="path">{useLocation().pathname}</p>;
  const show = (introduction, path = '/messages') => {
    auth.value = { currentUser: { id: 'u', introduction }, profileFromCache: false, updateCurrentUser: vi.fn() };
    return render(
      <MemoryRouter initialEntries={[path]}><IntroductionGate><App /></IntroductionGate><Where /></MemoryRouter>,
    );
  };

  // Loaded on demand: the first load may take longer than a query waits.
  beforeAll(() => import('../Introduction'));
  beforeEach(() => {
    usersApi.saveIntroductionStep.mockResolvedValue({});
    usersApi.completeIntroduction.mockResolvedValue(status({ completedVersion: 1 }));
  });
  afterEach(() => { cleanup(); vi.clearAllMocks(); });

  it('does not mount the app while the introduction is due', async () => {
    show(status());
    await screen.findByRole('heading', { name: 'Slide 1' });
    expect(App).not.toHaveBeenCalled();
  });

  it('shows the app at once to an account that has finished', () => {
    show(status({ completedVersion: 1 }));
    expect(screen.getByText('the app')).toBeTruthy();
  });

  it('waits for the server before showing slides from a saved profile', async () => {
    const at = (introduction, profileFromCache) => {
      auth.value = { currentUser: { id: 'u', introduction }, profileFromCache, updateCurrentUser: vi.fn() };
      return <MemoryRouter><IntroductionGate><App /></IntroductionGate></MemoryRouter>;
    };
    vi.useFakeTimers();
    try {
      const view = render(at(status(), true));
      await act(() => vi.advanceTimersByTimeAsync(1000));
      expect(screen.queryByRole('heading')).toBeNull();
      // The logo fills the wait, and it is decorative.
      const logo = document.querySelector('[data-introduction] img');
      expect(logo.getAttribute('src')).toBe('/logo.png');
      expect(logo.getAttribute('alt')).toBe('');
      expect(App).not.toHaveBeenCalled();
      // Finished in the app: the website goes straight in.
      view.rerender(at(status({ completedVersion: 1 }), false));
      expect(screen.getByText('the app')).toBeTruthy();
      expect(document.querySelector('[data-introduction]')).toBeNull();
      view.unmount();

      render(at(status(), true));
      await act(() => vi.advanceTimersByTimeAsync(1400));
      expect(screen.queryByRole('heading')).toBeNull();
      await act(() => vi.advanceTimersByTimeAsync(200));
      expect(slide('Slide 1')).toBeTruthy();
      expect(document.querySelector('[data-introduction] > img')).toBeNull();
    } finally {
      vi.useRealTimers();
    }
  });

  it('resumes where it was left, goes back and forward, and saves the step', async () => {
    show(status({ step: 2 }));
    await screen.findByRole('heading', { name: 'Slide 3' });
    fireEvent.click(screen.getByLabelText('Back'));
    expect(slide('Slide 2')).toBeTruthy();
    expect(usersApi.saveIntroductionStep).toHaveBeenLastCalledWith(1, 1);
    fireEvent.click(screen.getByLabelText('Next'));
    expect(slide('Slide 3')).toBeTruthy();
  });

  it('follows a swipe', async () => {
    show(status());
    await screen.findByRole('heading', { name: 'Slide 1' });
    const strip = document.querySelector('[class*=strip]');
    Object.defineProperty(strip, 'clientWidth', { value: 400 });
    fireEvent(window, new Event('resize'));
    strip.scrollLeft = 400;
    fireEvent.scroll(strip);
    expect(slide('Slide 2')).toBeTruthy();
    expect(usersApi.saveIntroductionStep).toHaveBeenLastCalledWith(1, 1);
  });

  it('cannot be dismissed with Escape', async () => {
    show(status());
    await screen.findByRole('heading', { name: 'Slide 1' });
    fireEvent.keyDown(document, { key: 'Escape' });
    expect(slide('Slide 1')).toBeTruthy();
  });

  it('finishes only when the server has recorded it, then opens Home', async () => {
    usersApi.completeIntroduction.mockRejectedValueOnce(new Error('offline'));
    show(status({ step: 4 }));
    const cta = await screen.findByLabelText(/get started/);
    fireEvent.click(cta);
    await screen.findByRole('alert');
    expect(auth.value.updateCurrentUser).not.toHaveBeenCalled();

    fireEvent.click(cta);
    await waitFor(() => expect(auth.value.updateCurrentUser).toHaveBeenCalledWith(
      { id: 'u', introduction: status({ completedVersion: 1 }) },
    ));
    expect(screen.getByTestId('path').textContent).toBe('/home');
  });

  it('keeps a link somebody was sent', async () => {
    show(status({ step: 4 }), '/g/abc');
    fireEvent.click(await screen.findByLabelText(/get started/));
    await waitFor(() => expect(auth.value.updateCurrentUser).toHaveBeenCalled());
    expect(screen.getByTestId('path').textContent).toBe('/g/abc');
  });
});
