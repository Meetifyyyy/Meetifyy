import { memo, useCallback, useMemo } from 'react';
import Avatar from '@shared/components/avatar/Avatar';
import { CollegeRepresentativeBadge } from '@shared/components/badges/CollegeRepresentativeBadge';
import { formatAcademic } from '@shared/academics/academicCatalog';
import sharedStyles from './skeletons/CampusShared.module.css';
import pageStyles from '../pages/DirectoryPage.module.css';

const styles = { ...sharedStyles, ...pageStyles };

/**
 * One directory row.
 *
 * The academic line used to be its own `<DirectorySubtitle>` component calling
 * `useAcademicSummary`, which calls `useAcademicCatalog` — a hook with three
 * `useState`s and an effect that awaits the catalogue. Rendered per card, that
 * was a promise subscription, three state slots and an extra render pass for
 * every student on screen, all resolving to the same shared module-level list.
 * The page loads the catalogue once now and passes it down, so a row costs one
 * `findCourse` over ~10 entries.
 *
 * Memoized because the grid re-renders on every keystroke in the search box and
 * on every page appended by the infinite scroll; without this, each of those
 * re-rendered every row already on screen. Requires a stable `onSelect`.
 */
/** A tap on the representative badge is the badge's, not the card's. */
const stopCardClick = (e) => e.stopPropagation();

const DirectoryCard = memo(function DirectoryCard({ user, courses, onSelect, isSelf = false }) {
  const summary = useMemo(
    () => formatAcademic(courses, user.course, user.branch, user.passingYear ?? user.currentYear, { branch: false }),
    [courses, user.course, user.branch, user.passingYear, user.currentYear],
  );

  const handleClick = useCallback(() => onSelect(user.username), [onSelect, user.username]);

  return (
    <div className={styles.directoryCard} onClick={handleClick}>
      {/* The representative badge sits on the avatar's lower-right edge,
          where a status mark usually goes, not in the name line. */}
      <span className={user.isCampusRep ? `${styles.avatarWrap} ${styles.avatarWrapRep}` : styles.avatarWrap}>
        <Avatar
          src={user.avatar}
          name={user.displayName || user.username}
          size="88px"
          /* 88px on screen against a 512px original — ask for the 160px variant. */
          thumbnail
        />
        {user.isCampusRep && (
          // Its own tap: it opens the badge's explanation, never the profile
          // behind it (the badge stops the click only on touch screens).
          <span className={styles.avatarBadgeSlot} onClick={stopCardClick}>
            <CollegeRepresentativeBadge
              isCampusRep
              user={user}
              size="lg"
              className={styles.avatarBadge}
            />
          </span>
        )}
      </span>
      <div className={`${styles.cardText} ${isSelf ? styles.cardTextSelf : ''}`}>
        {/* The name gives way to "(You)", never the other way round: a long
            name ends in an ellipsis, with the whole of it in the title. */}
        <h4 className={styles.cardNameRow} title={user.displayName || undefined}>
          <span className={styles.cardName}>{user.displayName}</span>
          {isSelf && <span className={styles.cardNameYou}>(You)</span>}
        </h4>
        <p className={styles.cardSubtitle}>
          {summary || 'Campus Member'}
        </p>
      </div>
    </div>
  );
});

export default DirectoryCard;
