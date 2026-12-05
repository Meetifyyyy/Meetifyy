import { Suspense, useCallback, useEffect, useState } from 'react';
import { useLocation, useNavigate } from 'react-router-dom';
import { useAuth } from '@shared/context/AuthContext';
import { usersApi } from '@shared/api/apiClient';
import { dueIntroduction } from './introductionStatus';
import { introductionScreen } from './loadIntroduction';
import styles from './IntroductionGate.module.css';

/** Links somebody was sent. Finishing opens them; anything else opens Home. */
const SHARED_LINK = /^\/(g|post)\/[^/]+/;

/**
 * The profile this browser saved is not an answer: the account may have
 * finished in the app. The slides wait for the server, but not for long: the
 * logo is on screen meanwhile, and 1.5 s covers a normal profile fetch.
 */
const LONGEST_WAIT = 1500;

function Slides(props) {
  const [Introduction] = useState(introductionScreen);
  return <Suspense fallback={null}><Introduction {...props} /></Suspense>;
}

/**
 * Shows the product introduction INSTEAD of the app until the server says this
 * account has finished it. The app is not mounted behind it, so there is no
 * Home to flash, scroll or reach by changing the address.
 */
export default function IntroductionGate({ children }) {
  const { currentUser, profileFromCache, updateCurrentUser } = useAuth();
  const { pathname } = useLocation();
  const navigate = useNavigate();
  const due = dueIntroduction(currentUser, profileFromCache);

  const unconfirmed = Boolean(due) && profileFromCache;
  const [waited, setWaited] = useState(false);
  useEffect(() => {
    if (!unconfirmed) return undefined;
    const timer = setTimeout(() => setWaited(true), LONGEST_WAIT);
    return () => clearTimeout(timer);
  }, [unconfirmed]);

  const finish = useCallback(async () => {
    const introduction = await usersApi.completeIntroduction(due);
    if (!SHARED_LINK.test(pathname)) navigate('/home', { replace: true });
    updateCurrentUser({ ...currentUser, introduction });
  }, [due, pathname, navigate, updateCurrentUser, currentUser]);

  if (!due) return children;

  return (
    <div className={styles.backdrop} data-introduction="">
      {unconfirmed && !waited && (
        // The same logo as the launch shell in index.html, so the wait reads as
        // a continuation of it. Decorative.
        <img className={styles.logo} src="/logo.png" alt="" aria-hidden="true" width="160" height="160" draggable={false} />
      )}
      {(!unconfirmed || waited) && (
        <Slides
          version={due}
          initialStep={currentUser?.introduction?.step ?? 0}
          onFinish={finish}
        />
      )}
    </div>
  );
}
