import { useEffect } from 'react';
import { useAuth } from '@shared/context/AuthContext';
import { showToast } from '@shared/utils/toast';
import styles from '../pages/SettingsRoute.module.css';
import { chooseContact, forgetSavedChoices, useContactChoices } from './contactChoices';

/** Same wording and order as the app (contact_panel.dart). */
const SETTINGS = [
  { key: 'whoCanAddToGroups', label: 'Add me to groups', desc: 'Who can add or invite you' },
  { key: 'whoCanInviteToActivities', label: 'Invite me to activities', desc: 'Who can send you invites' },
  { key: 'whoCanMention', label: 'Mention me', desc: 'Who can notify you with @' },
];

const OPTIONS = [
  { value: 'everyone', label: 'Everyone' },
  { value: 'following', label: 'People I follow' },
  { value: 'nobody', label: 'No one' },
];

/** @param {React.ComponentType} props.Select the settings page's own dropdown */
export default function ContactSettingsPanel({ Select }) {
  const { currentUser, updateSettings } = useAuth();
  const saved = currentUser?.settings || currentUser?.preferences || {};
  const choices = useContactChoices();
  useEffect(() => forgetSavedChoices(), []);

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
