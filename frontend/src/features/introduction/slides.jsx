import { memo } from 'react';
import Post from '@features/feed/components/post/Post';
import DirectoryCard from '@features/campus/components/DirectoryCard';
import CommunityRow from '@features/communities/components/directory/CommunityRow';
import CampusEventCardView from '@features/campus-events/components/CampusEventCardView';
import MessageBubble from '@features/messages/shared/components/MessageBubble';
import { MeetScene } from '@features/instant-match/components/art/CampusMap';
import Face from '@features/instant-match/components/art/Face';
import { MatchMark } from '@features/instant-match/components/decor/Decor';
import '@features/instant-match/styles/instant-match.css';
import '@features/instant-match/styles/match-popup.css';
import {
  CHAT, COMMUNITIES, COURSES, EVENTS, GREETINGS, HACK_POST, LAWN_POST, LIBRARY_POST, ME, PEOPLE,
  POLL_POST,
} from './previewData';
import university from './assets/university.webp';
import studentsGroup from './assets/students-group.webp';
import studentsWaving from './assets/students-waving.webp';
import chatBubble from './assets/chat-bubble.webp';
import friends from './assets/friends.webp';
import friendsShadow from './assets/friends-shadow.webp';
import photoShare from './assets/photo-share.webp';
import emojiLove from './assets/emoji-love.webp';
import emojiParty from './assets/emoji-party.webp';
import eventTicket from './assets/event-ticket.webp';
import locationPin from './assets/location-pin.webp';
import styles from './Introduction.module.css';

const noop = () => {};

const Campus = () => <Post postData={LAWN_POST} />;

const Conversation = () => (
  <div className={styles.sheet}>
    <div className={`im-scope ${styles.match}`}>
      <MeetScene variant="match" className={styles.matchScene}>
        <span className="im-pair">
          <Face className="im-pair-face im-pair-you" avatar={PEOPLE.aarav.avatar} name="Aarav" size={64} />
          <span className="im-pair-node"><MatchMark /></span>
          <Face className="im-pair-face im-pair-them" avatar={PEOPLE.sana.avatar} name="Sana" size={64} />
        </span>
      </MeetScene>
    </div>
    <div className={styles.chat}>
      {CHAT.map((msg) => (
        <MessageBubble key={msg.id} msg={msg} currentUser={{ id: ME }} onOpenMediaModal={noop} />
      ))}
    </div>
  </div>
);

const Communities = () => (
  <div className={styles.stack}>
    <CommunityRow community={COMMUNITIES[0]} showMembership={false} />
    <Post postData={POLL_POST} />
  </div>
);

/** The next event in front; the others open out from behind it on arrival. */
const Events = ({ page }) => (
  <div className={styles.posters}>
    {[EVENTS[0], EVENTS[2], EVENTS[1]].map((e) => (
      <div key={e.event.id} className={styles.poster} data-page={page}>
        <CampusEventCardView {...e} priority />
      </div>
    ))}
    <img className={`${styles.pop} ${styles.lovedIt}`} src={emojiLove} alt="" />
  </div>
);

/** Its streamers are drawn outwards as it goes off. */
const Popper = () => (
  <span className={`${styles.popper} ${styles.pop}`}>
    <svg viewBox="0 0 100 100" aria-hidden="true">
      <path pathLength="1" stroke="#f0284a" d="M48 36C38 18 58 4 46 -14S40 -42 52 -56" />
      <path pathLength="1" stroke="#2563eb" d="M56 40C56 20 80 14 74 -6S76 -30 88 -40" />
      <path pathLength="1" stroke="#ff9db2" d="M62 46C78 34 84 38 96 20S108 4 118 -4" />
    </svg>
    <img src={emojiParty} alt="" />
  </span>
);

/**
 * The friends who greet you. Everything here is placed from the size of the
 * group, as is the sun behind it, so it is the same picture on every screen.
 */
const Welcome = memo(function Welcome({ page }) {
  return (
    <div className={styles.photo} data-page={page}>
      <div className={styles.greetings}>
        {GREETINGS.map((msg, i) => (
          <div key={msg.id} className={styles.pop}>
            <MessageBubble msg={msg} currentUser={{ id: ME }} onOpenMediaModal={noop} />
            {i === 0 ? <img className={styles.pop} src={emojiLove} alt="" /> : <Popper />}
          </div>
        ))}
      </div>
      <img className={styles.shadow} src={friendsShadow} alt="" />
      <img className={styles.friends} src={friends} alt="" />
    </div>
  );
});

const People = () => (
  <div className={styles.people}>
    {[PEOPLE.zoya, PEOPLE.kabir].map((user) => (
      <DirectoryCard key={user.id} user={user} courses={COURSES} onSelect={noop} />
    ))}
  </div>
);

const CodeCircle = () => (
  <div className={styles.stack}>
    <CommunityRow community={COMMUNITIES[1]} showMembership={false} />
    <Post postData={HACK_POST} />
  </div>
);

/**
 * `Picture` fills its slide by itself; the others show a `Preview`.
 * `crowd` looks over the top of the preview. `Aside` is a second card, where a
 * wide screen has room for one. `edge` stands on the slide's left edge, half of
 * it on the slide before, so every slide shows a piece of the next one.
 */
export const SLIDES = [
  {
    title: 'Your campus, all in one place.',
    text: 'People, posts and campus updates. Right here.',
    Preview: Campus,
    Aside: () => <Post postData={LIBRARY_POST} />,
    crowd: studentsGroup,
    edge: university,
  },
  {
    title: 'Your next conversation starts here.',
    text: 'Discover students. Connect. Say hello.',
    Preview: Conversation,
    Aside: People,
    crowd: studentsWaving,
    edge: chatBubble,
  },
  {
    title: 'Find your people.',
    text: 'Join communities. Share what’s on your mind.',
    Preview: Communities,
    Aside: CodeCircle,
    crowd: friends,
    edge: photoShare,
  },
  {
    title: 'There’s always something happening.',
    text: 'Discover campus events and things to do.',
    Preview: Events,
    edge: eventTicket,
  },
  {
    title: 'You’re in. Make yourself at home.',
    Picture: Welcome,
    edge: locationPin,
  },
];
