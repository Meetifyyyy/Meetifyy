import { useState, useEffect, useRef, useCallback } from 'react';
import { Link, useNavigate } from 'react-router-dom';
import { supabase } from '@shared/context/AuthContext';
import { isRecoveryTab, clearRecoveryTab } from '@shared/lib/supabase';
import { CheckCircle2, XCircle } from '@shared/components/icons';
import { apiClient } from '@shared/api/apiClient';
import { validatePassword } from '../shared/passwordRules';
import {
  AuthShell,
  AuthHeading,
  PasswordField,
  AuthButton,
  AuthAlert,
  AuthStatus,
  styles as s,
} from '../shared/ui';
import { AUTH_STORIES } from '../shared/ui/authStories';

const tokenInAddress = () => new URLSearchParams(window.location.hash.slice(1)).get('token') || '';

// valid → updating → success, or expired: the link is invalid, used or too old.
export default function ResetPasswordPage() {
  const [token] = useState(tokenInAddress);
  const [uiState, setUiState] = useState(token ? 'valid' : 'expired');
  // Kept in memory only: not left in the address bar or the history.
  useEffect(() => {
    if (token) window.history.replaceState(window.history.state, '', window.location.pathname);
  }, [token]);
  const [password, setPassword] = useState('');
  const [confirmPassword, setConfirmPassword] = useState('');
  // Where a rejected submit is reported: a message under the field it is about
  // (`passwordError`, `confirmError`), or the shared auth alert for anything
  // that is not about one field (`formError`). `alertNonce` re-raises the
  // alert when the same failure repeats.
  const [passwordError, setPasswordError] = useState(null);
  const [confirmError, setConfirmError] = useState(null);
  const [formError, setFormError] = useState(null);
  const [alertNonce, setAlertNonce] = useState(0);
  // Guards against concurrent form submissions in the narrow window between a
  // rapid second click and the `updating` UI state propagating to the button.
  const isSubmittingRef = useRef(false);

  const navigate = useNavigate();
  // Phones: the header back button. Reset is reached from an email link, so
  // there is usually no in-app page behind it; login is where "back" goes.
  // Leaving abandons the recovery session through the unmount effect below.
  const handleBack = useCallback(() => navigate('/login', { replace: true }), [navigate]);

  const clearErrors = () => {
    setPasswordError(null);
    setConfirmError(null);
    setFormError(null);
  };

  // A reset link from Supabase itself is not accepted here, but opening one
  // leaves a sign-in in this tab: drop it, or the next login sends no token.
  useEffect(() => {
    return () => {
      if (!isRecoveryTab()) return;
      clearRecoveryTab();
      supabase.auth.signOut().catch(() => {});
    };
  }, []);

  // ─── Auto-redirect after success ──────────────────────────────────────────
  useEffect(() => {
    if (uiState !== 'success') return;
    const t = setTimeout(() => navigate('/login', { replace: true }), 3000);
    return () => clearTimeout(t);
  }, [uiState, navigate]);

  // ─── Password update ───────────────────────────────────────────────────────
  const handleSubmit = async (e) => {
    e.preventDefault();

    // Ref-based guard prevents concurrent submissions from rapid double-clicks,
    // and also guards against calling this while not in the `valid` state
    // (e.g. if React has not yet propagated the `updating` state to the button).
    if (isSubmittingRef.current || uiState !== 'valid') return;

    /*
     * The password is used exactly as entered. It is NOT trimmed.
     *
     * This used to store `password.trim()` while the login form sends what the
     * user typed untouched, so the two disagreed the moment a password had
     * leading or trailing whitespace — which a password manager, a paste, or a
     * mobile keyboard that appends a space after autocorrect will all produce.
     * The reset reported success and the new password then failed at login,
     * which is the worst possible failure for this screen: the account is
     * locked with a password the user just watched being accepted.
     *
     * Trimming also made the confirmation field lie. "secret " and "secret"
     * compared equal, so the user confirmed a password they had not typed.
     *
     * Whitespace is a legitimate password character. The only correct move is
     * to leave it alone at every point in the round trip.
     */
    // Same rules, same wording as signup - see passwordRules.
    const problem = validatePassword(password);
    if (problem) {
      setPasswordError(problem);
      return;
    }
    if (password !== confirmPassword) {
      setConfirmError("Passwords don't match");
      return;
    }
    clearErrors();

    isSubmittingRef.current = true;
    setUiState('updating');

    try {
      // Also signs the account out everywhere and emails its owner.
      await apiClient.post('/api/auth/password-reset', {
        token,
        password,
        timezone: Intl.DateTimeFormat().resolvedOptions().timeZone,
      });
      setUiState('success');
    } catch (err) {
      if (err?.status === 410) {
        setUiState('expired');
        return;
      }
      // Back to the form, to try again.
      setUiState('valid');
      isSubmittingRef.current = false;
      if (err?.code === 'same_password') {
        // About the New Password field, so it is said there, and briefly.
        setPasswordError('Choose a different password than your old one.');
      } else {
        setFormError(err?.message || "Couldn't update password");
        setAlertNonce((n) => n + 1);
      }
    }
    // isSubmittingRef is intentionally NOT reset on success — there should be
    // no way to re-submit after a password has been changed.
  };

  const isUpdating = uiState === 'updating';

  return (
    <AuthShell
      headline={AUTH_STORIES['/reset-password'].headline}
      subtext={AUTH_STORIES['/reset-password'].subtext}
      onBack={handleBack}
    >
      <div className={s.content}>
        {uiState === 'expired' && (
          <AuthStatus
            icon={XCircle}
            tone="error"
            title="Reset link expired"
            description="This password reset link is invalid or has expired. Please request a new one."
          >
            <Link to="/forgot-password" className={s.button}>
              Request new link
            </Link>
            <Link to="/login" className={`${s.button} ${s.buttonGhost}`}>
              Back to login
            </Link>
          </AuthStatus>
        )}

        {uiState === 'success' && (
          <AuthStatus
            icon={CheckCircle2}
            tone="success"
            title="Password updated"
            description="Your password has been reset successfully. Redirecting to login in a moment…"
          >
            <Link to="/login" replace className={`${s.button} ${s.buttonGhost}`}>
              Log in now
            </Link>
          </AuthStatus>
        )}

        {(uiState === 'valid' || uiState === 'updating') && (
          <>
            <AuthHeading title="Set new password" subtitle="Choose a strong, secure password." />

            <form onSubmit={handleSubmit} className={s.form} noValidate>
              <PasswordField
                id="reset-new-password"
                label="New Password"
                autoComplete="new-password"
                value={password}
                error={passwordError}
                onChange={(e) => { setPassword(e.target.value); if (passwordError || formError) { setPasswordError(null); setFormError(null); } }}
                disabled={isUpdating}
              />

              <PasswordField
                id="reset-confirm-password"
                label="Confirm New Password"
                autoComplete="new-password"
                value={confirmPassword}
                error={confirmError}
                onChange={(e) => { setConfirmPassword(e.target.value); if (confirmError || formError) { setConfirmError(null); setFormError(null); } }}
                disabled={isUpdating}
              />

              <AuthAlert tone="error" title="Couldn't update password" autoHideMs={5000} nonce={alertNonce}>
                {formError}
              </AuthAlert>

              <AuthButton
                type="submit"
                loading={isUpdating}
                loadingText="Updating..."
                disabled={!password || !confirmPassword}
                className={s.primaryAction}
              >
                Update Password
              </AuthButton>
            </form>
          </>
        )}
      </div>
    </AuthShell>
  );
}
