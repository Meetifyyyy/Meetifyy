/** @vitest-environment jsdom */
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { dropStaticPage, hasStaticPage, replaceStaticPage } from '../staticPage';

describe('the page the build wrote into the HTML', () => {
  beforeEach(() => {
    window.scrollTo = vi.fn();
    document.head.innerHTML = '<style id="static-page-style"></style>';
    document.body.innerHTML = '<div id="static-page"><h1>Hi</h1></div><div id="root"><h1>Hi</h1></div>';
  });
  afterEach(() => {
    document.head.innerHTML = '';
    document.body.innerHTML = '';
  });

  it('is removed with its styles, at the same scroll position', () => {
    window.scrollY = 420;
    dropStaticPage();
    expect(hasStaticPage()).toBe(false);
    expect(document.getElementById('static-page-style')).toBeNull();
    expect(window.scrollTo).toHaveBeenCalledWith({ top: 420, behavior: 'instant' });
  });

  it('gives way once the app has drawn the page, and only once', async () => {
    replaceStaticPage();
    await vi.waitFor(() => expect(hasStaticPage()).toBe(false));
    window.scrollTo.mockClear();
    replaceStaticPage();
    dropStaticPage();
    expect(window.scrollTo).not.toHaveBeenCalled();
  });
});
