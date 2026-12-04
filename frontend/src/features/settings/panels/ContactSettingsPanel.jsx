import { useEffect } from 'react';
import { useAuth } from '@shared/context/AuthContext';
import { showToast } from '@shared/utils/toast';
import styles from '../pages/SettingsRoute.module.css';
import { chooseContact, forgetSavedChoices, refreshChoices, useContactChoices } from './contactChoices';

/** Same wording and order as the app (contact_panel.dart). */
const SETTINGS = [
  { key: 'whoCanAddToGroups', label: 'Add me to groups', desc: 'Who can add or invite you' },
  { key: 'whoCanInviteToActivities', label: 'Invite me to activities', desc: 'Who can send you invites' },
];

const OPTIONS = [
  { value: 'everyone', label: 'Everyone' },
  { value: 'following', label: 'People I follow' },
  { value: 'nobody', label: 'No one' },
];

/** @param {React.ComponentType} props.Select the settings page's own dropdown */
export default function ContactSettingsPanel({ Select }) {
  const { currentUser, updateSettings, refreshCurrentUser } = useAuth();
  const saved = currentUser?.settings || currentUser?.preferences || {};
  const choices = useContactChoices();
  useEffect(() => forgetSavedChoices(), []);
  // A choice may have been changed on another device: read it again as the page
  // opens and whenever this window is looked at again.
  useEffect(() => {
    const refresh = () => void refreshChoices(refreshCurrentUser);
    refresh();
    window.addEventListener('focus', refresh);
    return () => window.removeEventListener('focus', refresh);
  }, [refreshCurrentUser]);

  const choose = (key, value) =>
    chooseContact(key, value, updateSettings, () =>
      showToast("Couldn't save your choice. Try again.", 'error'),
    );

  return (
    <div className={`${styles.body} animate-in`}>
      <div className={styles.group}>
        {SETTINGS.map((setting, i) => (
          <div key={setting.key}>
            {i > 0 && <div className={styles.nestedDivider} />}
            <div className={`${styles.toggleRow} ${styles.choiceRow}`}>
              <div className={styles.toggleInfo}>
                <span id={`${setting.key}-label`} className={styles.rowLabel}>{setting.label}</span>
                <span id={`${setting.key}-desc`} className={styles.toggleDesc}>{setting.desc}</span>
              </div>
              <div className={styles.choiceSelect}>
                <Select
                  plain
                  id={setting.key}
                  labelledBy={`${setting.key}-label`}
                  describedBy={`${setting.key}-desc`}
                  value={choices[setting.key] || saved[setting.key] || 'everyone'}
                  onChange={(value) => choose(setting.key, value)}
                  options={OPTIONS}
                />
              </div>
            </div>
          </div>
        ))}
      </div>
      <p className={styles.choiceNote}>Groups and activities you’re already in stay as they are. Messages from people you don’t follow wait in Requests.</p>
    </div>
  );
}
