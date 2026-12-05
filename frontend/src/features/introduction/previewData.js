/**
 * Representative content for the introduction's previews. The components that
 * draw it are the app's own; only the people, posts and events are made up.
 * Pictures are inlined: the app treats any other relative address as a stored
 * media key and would ask the API for it.
 */
import { formatCardDateBadge } from '@features/campus-events/utils/formatEvent';
import aarav from './assets/avatar-aarav.webp?inline';
import sana from './assets/avatar-sana.webp?inline';
import kabir from './assets/avatar-kabir.webp?inline';
import meera from './assets/avatar-meera.webp?inline';
import zoya from './assets/avatar-zoya.webp?inline';
import lawn from './assets/photo-lawn.webp?inline';
import music from './assets/cover-music.webp?inline';
import code from './assets/cover-code.webp?inline';
import concert from './assets/poster-concert.webp?inline';
import holi from './assets/poster-holi.webp?inline';
import cricket from './assets/poster-cricket.webp?inline';

const minutesAgo = (n) => new Date(Date.now() - n * 60_000).toISOString();

export const PEOPLE = {
  aarav: { id: 'intro-aarav', username: 'aarav.m', displayName: 'Aarav Mehta', avatar: aarav, course: 'btech', passingYear: 2028 },
  sana: { id: 'intro-sana', username: 'sana_iq', displayName: 'Sana Iqbal', avatar: sana, course: 'bdes', passingYear: 2027 },
  kabir: { id: 'intro-kabir', username: 'kabir.rao', displayName: 'Kabir Rao', avatar: kabir, course: 'bba', passingYear: 2029 },
  meera: { id: 'intro-meera', username: 'meera', displayName: 'Meera Joshi', avatar: meera, course: 'btech', passingYear: 2028 },
  zoya: { id: 'intro-zoya', username: 'zoya.k', displayName: 'Zoya Khan', avatar: zoya, course: 'ba', passingYear: 2027 },
};

/** The two lines of the academic catalogue the cards above read from. */
export const COURSES = [
  { id: 'btech', name: 'B.Tech', branches: [] },
  { id: 'bdes', name: 'B.Des', branches: [] },
  { id: 'bba', name: 'BBA', branches: [] },
  { id: 'ba', name: 'BA', branches: [] },
];

const post = (id, author, minutes, rest) => ({
  id,
  authorId: author.id,
  author,
  createdAt: minutesAgo(minutes),
  canDelete: false,
  ...rest,
});

export const LAWN_POST = post('intro-post-lawn', PEOPLE.meera, 12, {
  text: 'Last class got cancelled. You know where to find us.',
  media: [{ type: 'image', url: lawn, width: 640, height: 400 }],
  likes: 48,
  likesCount: 48,
  commentsCount: 9,
});

export const LIBRARY_POST = post('intro-post-library', PEOPLE.kabir, 34, {
  text: 'Library is open till midnight this week.',
  likes: 31,
  likesCount: 31,
  commentsCount: 4,
});

export const HACK_POST = post('intro-post-hack', PEOPLE.aarav, 48, {
  text: 'Hack night on Saturday. Bring a laptop and snacks.',
  likes: 37,
  likesCount: 37,
  commentsCount: 11,
});

export const POLL_POST = post('intro-post-poll', PEOPLE.zoya, 26, {
  text: 'Where are we going after the last exam?',
  poll: {
    options: [
      { id: 'hills', text: 'The hills', votes: 62 },
      { id: 'beach', text: 'The beach', votes: 41 },
      { id: 'sleep', text: 'Straight to bed', votes: 27 },
    ],
    totalVotes: 130,
    userVotedOptionId: 'hills',
  },
  likes: 22,
  likesCount: 22,
  commentsCount: 14,
});

export const COMMUNITIES = [
  { id: 'intro-music', name: 'Music Club', description: 'Jam sessions every Friday', memberCount: 312, membersCount: 312, avatar: music, color: '#2563EB' },
  { id: 'intro-code', name: 'Code Circle', description: 'Build things together', memberCount: 486, membersCount: 486, avatar: code, color: '#0F766E' },
];

const event = (id, title, hostedBy, venue, days, posterSrc) => {
  const start = new Date();
  start.setDate(start.getDate() + days);
  start.setHours(17, 0, 0, 0);
  const startTime = start.toISOString();
  return {
    event: { id, title, hostedBy, venue, startTime, endTime: new Date(start.getTime() + 3 * 3600_000).toISOString() },
    posterSrc,
    formattedDate: formatCardDateBadge(startTime),
  };
};

export const EVENTS = [
  event('intro-concert', 'Campus Night Live', 'Music Club', 'Open Air Theatre', 4, concert),
  event('intro-colours', 'Colours on the Lawn', 'Student Council', 'Central Lawn', 9, holi),
  event('intro-cricket', 'Inter-Hostel Cricket', 'Sports Club', 'Main Ground', 12, cricket),
];

export const ME = 'intro-me';
export const CHAT = [
  { id: 'intro-m1', senderId: PEOPLE.sana.id, senderName: 'Sana', status: 'read', createdAt: minutesAgo(3), text: 'Hey! Coffee near the library?' },
  { id: 'intro-m2', senderId: ME, from: 'me', status: 'read', createdAt: minutesAgo(2), text: 'On my way' },
];

export const GREETINGS = [
  { id: 'intro-g1', senderId: PEOPLE.kabir.id, senderName: 'Kabir', createdAt: minutesAgo(1), text: 'Hey, you made it!' },
  { id: 'intro-g2', senderId: PEOPLE.zoya.id, senderName: 'Zoya', createdAt: minutesAgo(0), text: 'We saved you a seat.' },
];
