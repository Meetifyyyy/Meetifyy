import { Suspense, useCallback, useState } from 'react';
import { useLocation, useNavigate } from 'react-router-dom';
import { useAuth } from '@shared/context/AuthContext';
import { usersApi } from '@shared/api/apiClient';
import { dueIntroduction } from './introductionStatus';
import { introductionScreen } from './loadIntroduction';
import styles from './IntroductionGate.module.css';

/** Links somebody was sent. Finishing opens them; anything else opens Home. */
const SHARED_LINK = /^\/(g|post)\/[^/]+/;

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

  const finish = useCallback(async () => {
    const introduction = await usersApi.completeIntroduction(due);
    if (!SHARED_LINK.test(pathname)) navigate('/home', { replace: true });
    updateCurrentUser({ ...currentUser, introduction });
  }, [due, pathname, navigate, updateCurrentUser, currentUser]);

  if (!due) return children;

  return (
    <div className={styles.backdrop} data-introduction="">
      {/* No wait for the server: the saved profile decides at once, and the
          refresh after every load corrects it in place (an account that
          finished in the app leaves the slides as soon as the server says so). */}
      <Slides
        version={due}
        initialStep={currentUser?.introduction?.step ?? 0}
        onFinish={finish}
      />
    </div>
  );
}
