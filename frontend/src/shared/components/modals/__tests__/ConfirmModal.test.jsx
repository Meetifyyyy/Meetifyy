/** @vitest-environment jsdom */
import { afterEach, expect, it, vi } from 'vitest';
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import ConfirmModal from '../ConfirmModal';

afterEach(cleanup);

it('takes the focus, and Escape cancels it', async () => {
  const onCancel = vi.fn();
  const onConfirm = vi.fn();
  render(<ConfirmModal title="Not sent" cancelText={null} confirmText="OK" onCancel={onCancel} onConfirm={onConfirm} />);
  expect(document.activeElement).toBe(screen.getByRole('button', { name: 'OK' }));
  fireEvent.keyDown(document.activeElement, { key: 'Escape' });
  await waitFor(() => expect(onCancel).toHaveBeenCalledTimes(1));
  expect(onConfirm).not.toHaveBeenCalled();
});
