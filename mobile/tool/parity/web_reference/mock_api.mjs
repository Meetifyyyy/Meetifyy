// Fake Meetifyy API for reference captures: invented people and posts only,
// answered through CDP request interception, so the shipped bundle renders
// signed-in screens with nothing leaving the machine. Unknown GETs answer []
// (list consumers call .map), unknown writes {}; every request is logged so a
// new screen's needs show up in `requests`.

const svg = (body, w = 400, h = 400) =>
  `data:image/svg+xml,${encodeURIComponent(`<svg xmlns="http://www.w3.org/2000/svg" width="${w}" height="${h}" viewBox="0 0 ${w} ${h}">${body}</svg>`)}`;

/** A flat two-colour avatar with initials (no real photos). */
export const avatar = (initials, a, b) =>
  svg(
    `<defs><linearGradient id="g" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="${a}"/><stop offset="1" stop-color="${b}"/></linearGradient></defs><rect width="400" height="400" fill="url(#g)"/><text x="200" y="245" font-family="sans-serif" font-size="150" font-weight="700" fill="#fff" text-anchor="middle">${initials}</text>`,
  );

/** A landscape-ish placeholder photo. */
export const photo = (a, b, w = 1080, h = 1350) =>
  svg(
    `<defs><linearGradient id="g" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="${a}"/><stop offset="1" stop-color="${b}"/></linearGradient></defs><rect width="${w}" height="${h}" fill="url(#g)"/><circle cx="${w * 0.7}" cy="${h * 0.3}" r="${w * 0.12}" fill="#fff" fill-opacity=".55"/><path d="M0 ${h * 0.8} L${w * 0.35} ${h * 0.5} L${w * 0.6} ${h * 0.72} L${w * 0.8} ${h * 0.58} L${w} ${h * 0.78} V${h} H0Z" fill="#000" fill-opacity=".25"/>`,
    w,
    h,
  );

const NOW = Date.now();
const ago = (min) => new Date(NOW - min * 60_000).toISOString();

export const me = {
  id: 'u-me',
  username: 'aarav.k',
  displayName: 'Aarav Kapoor',
  email: 'aarav@example.test',
  avatar: avatar('AK', '#6d5dfc', '#22c1c3'),
  bio: 'Second year, CSE. Coffee, code, and late-night football.',
  verificationStatus: 'VERIFIED',
  campusAffiliation: 'STUDENT',
  collegeId: 'c-1',
  college: { id: 'c-1', name: 'Northfield Institute of Technology', shortName: 'NIT-N' },
  followersCount: 248,
  followingCount: 191,
  postsCount: 12,
  createdAt: ago(60 * 24 * 300),
  // Finished, as on the real server: without it a saved profile counts as
  // never having seen the introduction and flashes it on every cold start.
  introduction: { version: 1, completedVersion: 1, step: 0 },
};

const people = [
  { id: 'u-1', username: 'meera.s', displayName: 'Meera Sharma', avatar: avatar('MS', '#ff7a59', '#ffb347') },
  { id: 'u-2', username: 'kabir_dev', displayName: 'Kabir Singh', avatar: avatar('KS', '#3a7bd5', '#00d2ff') },
  { id: 'u-3', username: 'ananya.r', displayName: 'Ananya Rao', avatar: avatar('AR', '#c471f5', '#fa71cd') },
  { id: 'u-4', username: 'rohan.m', displayName: 'Rohan Mehta', avatar: avatar('RM', '#11998e', '#38ef7d') },
];

const communities = [
  { id: 'comm-1', name: 'Robotics & AI', avatar: avatar('RA', '#4f46e5', '#06b6d4'), color: '#4f46e5', memberCount: 142, isJoined: true, lastPostAt: ago(25) },
  { id: 'comm-2', name: 'Campus Football', avatar: avatar('CF', '#16a34a', '#22c55e'), color: '#16a34a', memberCount: 89, isJoined: true, lastPostAt: ago(110) },
  { id: 'comm-3', name: 'Design Guild', avatar: avatar('DG', '#db2777', '#f43f5e'), color: '#db2777', memberCount: 64, isJoined: true, lastPostAt: ago(320) },
];

const commentsByPost = {
  'p-1': [
    {
      id: 'cm-1',
      postId: 'p-1',
      parentId: null,
      authorId: people[1].id,
      author: people[1],
      text: 'Best view on campus honestly. Save a spot on the east bench!',
      mentions: [],
      likeCount: 5,
      likesCount: 5,
      isLiked: false,
      hasLiked: false,
      isDeleted: false,
      canDelete: false,
      createdAt: ago(30),
    },
    {
      id: 'cm-2',
      postId: 'p-1',
      parentId: 'cm-1',
      authorId: people[0].id,
      author: people[0],
      text: '@kabir_dev Already held! Bring coffee from the kiosk.',
      mentions: [{ userId: people[1].id, username: people[1].username, start: 0, end: 10 }],
      likeCount: 2,
      likesCount: 2,
      isLiked: true,
      hasLiked: true,
      isDeleted: false,
      canDelete: false,
      createdAt: ago(24),
    },
    {
      id: 'cm-3',
      postId: 'p-1',
      parentId: null,
      authorId: me.id,
      author: { id: me.id, username: me.username, displayName: me.displayName, avatar: me.avatar },
      text: 'Heading up in ten minutes after the algorithms tutorial.',
      mentions: [],
      likeCount: 1,
      likesCount: 1,
      isLiked: false,
      hasLiked: false,
      isDeleted: false,
      canDelete: true,
      createdAt: ago(15),
    },
  ],
};

const posts = [
  {
    id: 'p-1',
    authorId: people[0].id,
    author: { ...people[0], isCampusRep: true, collegeName: 'NIT-N' },
    communityId: communities[2].id,
    community: communities[2],
    text: 'Golden hour from the library terrace today. Exams can wait five minutes. #campuslife',
    content: 'Golden hour from the library terrace today. Exams can wait five minutes. #campuslife',
    media: [{ url: photo('#f6d365', '#fda085'), type: 'image', width: 1080, height: 1350 }],
    likeCount: 132,
    likesCount: 132,
    commentCount: 18,
    commentsCount: 18,
    isLiked: false,
    hasLiked: false,
    isBookmarked: false,
    hasBookmarked: false,
    isSaved: false,
    createdAt: ago(42),
  },
  {
    id: 'p-2',
    authorId: people[1].id,
    author: people[1],
    text: 'Anyone up for a 5-a-side on Saturday morning? We need two more. Ground behind hostel C, 7 am.',
    content: 'Anyone up for a 5-a-side on Saturday morning? We need two more. Ground behind hostel C, 7 am.',
    media: [],
    poll: {
      question: 'Saturday kick-off slot?',
      totalVotes: 18,
      userVotedOptionId: null,
      options: [
        { id: 'opt-1', text: '7:00 AM — beat the heat', votes: 11 },
        { id: 'opt-2', text: '8:30 AM — sleep in a bit', votes: 7 },
      ],
    },
    likeCount: 24,
    likesCount: 24,
    commentCount: 9,
    commentsCount: 9,
    isLiked: true,
    hasLiked: true,
    isBookmarked: false,
    hasBookmarked: false,
    isSaved: false,
    createdAt: ago(180),
  },
  {
    id: 'p-3',
    authorId: people[2].id,
    author: people[2],
    text: 'Our design club poster drop is live. Swipe through and tell us your favourite.',
    content: 'Our design club poster drop is live. Swipe through and tell us your favourite.',
    media: [
      { url: photo('#a18cd1', '#fbc2eb'), type: 'image', width: 1080, height: 1080 },
      { url: photo('#84fab0', '#8fd3f4'), type: 'image', width: 1080, height: 1080 },
    ],
    linkPreview: {
      url: 'https://meetifyy.app/about',
      site: 'MEETIFYY.APP',
      title: 'Design Guild Annual Showcase',
      description: 'Posters, zines and interactive prototypes from 40 student designers.',
      image: photo('#a18cd1', '#fbc2eb', 400, 300),
    },
    likeCount: 87,
    likesCount: 87,
    commentCount: 31,
    commentsCount: 31,
    isLiked: false,
    hasLiked: false,
    isBookmarked: true,
    hasBookmarked: true,
    isSaved: true,
    createdAt: ago(60 * 26),
  },
];

const json = (status, body) => ({ status, body });

/** The signed-in user's own post, for the `own-post` scenario (its menu has Delete). */
const ownPost = {
  id: 'p-0',
  authorId: me.id,
  author: { id: me.id, username: me.username, displayName: me.displayName, avatar: me.avatar },
  text: 'Notes from the robotics club demo day are up on the board outside lab 2.',
  content: 'Notes from the robotics club demo day are up on the board outside lab 2.',
  media: [],
  likeCount: 6,
  likesCount: 6,
  commentCount: 1,
  commentsCount: 1,
  isLiked: false,
  hasLiked: false,
  isBookmarked: false,
  hasBookmarked: false,
  isSaved: false,
  canDelete: true,
  createdAt: ago(12),
};

/**
 * Returns the handler and the log of every request it saw. [scenario] bends
 * one answer: `update-blocked` / `update-outdated` (the version gate; the shim
 * reports app version 99.0.0); `own-post` puts a post of the signed-in user
 * first in the feed (its menu offers Delete, which opens ConfirmModal);
 * `empty-feed` / `feed-error` answer the feed with nothing / a 500 (the
 * state views); `offline` is the native shim's (Network reports no
 * connection). A single post that is not the feed is always a 404 (the
 * not-found state).
 */
/** A small academic catalog (GET /api/academics/catalog). */
const catalog = [
  { id: 'btech', name: 'B.Tech', branches: [{ id: 'cse', name: 'Computer Science and Engineering' }, { id: 'ece', name: 'Electronics and Communication' }, { id: 'me', name: 'Mechanical Engineering' }] },
  { id: 'bba', name: 'BBA', branches: [{ id: 'general', name: 'General' }] },
  { id: 'mba', name: 'MBA', branches: [{ id: 'finance', name: 'Finance' }, { id: 'marketing', name: 'Marketing' }] },
];

export function createMockApi({ scenario = '' } = {}) {
  const requests = [];
  const version =
    scenario === 'update-blocked'
      ? { minimumVersion: '100.0.0', latestVersion: '100.0.0', updateUrl: 'https://play.google.com/store/apps/details?id=app.meetifyy' }
      : scenario === 'update-outdated'
        ? { minimumVersion: '0.0.0', latestVersion: '100.0.0', updateUrl: 'https://play.google.com/store/apps/details?id=app.meetifyy' }
        : { minimumVersion: '0.0.0', latestVersion: '0.0.0', updateUrl: '' };
  const session = () =>
    json(200, {
      accessToken: 'mock-access-token',
      refreshToken: 'mock-refresh-token',
      expiresIn: 3600,
      sessionId: 'mock-session',
      user: me,
      meta: {},
    });
  const routes = [
    // Any identifier and password sign in as the invented user.
    ['POST', /^\/api\/auth\/login$/, session],
    ['POST', /^\/api\/auth\/session\/refresh$/, session],
    ['POST', /^\/api\/auth\/session\/logout$/, () => json(200, { success: true })],
    ['GET', /^\/api\/auth\/session$/, () => json(200, { user: me, meta: {} })],
    ['GET', /^\/api\/app\/version$/, () => json(200, { android: version })],
    ['GET', /^\/api\/posts\/feed/, () =>
      scenario === 'feed-error'
        ? json(500, { message: 'Internal server error' })
        : json(200, { posts: scenario === 'empty-feed' ? [] : scenario === 'own-post' ? [ownPost, ...posts] : posts, nextCursor: null })],
    ['GET', /^\/api\/posts\/bookmarks/, () =>
      json(200, { posts: scenario === 'empty-saved' ? [] : [posts[2]], nextCursor: null })],
    ['POST', /^\/api\/posts$/, ({ body }) =>
      json(201, {
        id: 'p-created',
        authorId: me.id,
        author: { id: me.id, username: me.username, displayName: me.displayName, avatar: me.avatar },
        text: String(body?.text ?? ''),
        content: String(body?.text ?? ''),
        media: [],
        poll: body?.poll
          ? {
              question: String(body.poll.question ?? 'Poll'),
              totalVotes: 0,
              userVotedOptionId: null,
              options: (Array.isArray(body.poll.options) ? body.poll.options : []).map((text, idx) => ({
                id: `opt-created-${idx + 1}`,
                text: String(text),
                votes: 0,
              })),
            }
          : null,
        mentions: Array.isArray(body?.mentions) ? body.mentions : [],
        likeCount: 0,
        likesCount: 0,
        commentCount: 0,
        commentsCount: 0,
        isLiked: false,
        hasLiked: false,
        isBookmarked: false,
        hasBookmarked: false,
        canDelete: true,
        createdAt: new Date().toISOString(),
      })],
    ['GET', /^\/api\/posts\/([^/]+)\/comments$/, ({ url }) => {
      const m = /^\/api\/posts\/([^/]+)\/comments$/.exec(url.pathname);
      const id = m?.[1] ?? '';
      return json(200, { comments: commentsByPost[id] ?? [], nextCursor: null });
    }],
    ['POST', /^\/api\/posts\/([^/]+)\/comments$/, ({ url, body }) => {
      const m = /^\/api\/posts\/([^/]+)\/comments$/.exec(url.pathname);
      const postId = m?.[1] ?? 'p-1';
      return json(201, {
        id: 'cm-created',
        postId,
        parentId: body?.parentId ?? null,
        authorId: me.id,
        author: { id: me.id, username: me.username, displayName: me.displayName, avatar: me.avatar },
        text: String(body?.text ?? ''),
        mentions: Array.isArray(body?.mentions) ? body.mentions : [],
        likeCount: 0,
        likesCount: 0,
        isLiked: false,
        hasLiked: false,
        isDeleted: false,
        canDelete: true,
        createdAt: new Date().toISOString(),
      });
    }],
    ['POST', /^\/api\/posts\/comments\/([^/]+)\/like$/, () => json(200, { liked: true, version: 2 })],
    ['POST', /^\/api\/posts\/comments\/([^/]+)\/unlike$/, () => json(200, { liked: false, version: 3 })],
    ['DELETE', /^\/api\/posts\/comments\/([^/]+)$/, () => json(200, { deleted: true })],
    ['POST', /^\/api\/posts\/([^/]+)\/like$/, () => json(200, { liked: true, version: 2 })],
    ['POST', /^\/api\/posts\/([^/]+)\/unlike$/, () => json(200, { liked: false, version: 3 })],
    ['POST', /^\/api\/posts\/([^/]+)\/bookmark$/, () => json(200, { bookmarked: true })],
    ['DELETE', /^\/api\/posts\/([^/]+)\/bookmark$/, () => json(200, { bookmarked: false })],
    ['POST', /^\/api\/posts\/([^/]+)\/vote$/, ({ body }) => {
      const optId = String(body?.optionId ?? 'opt-1');
      return json(200, {
        poll: {
          question: 'Saturday kick-off slot?',
          totalVotes: 19,
          userVotedOptionId: optId,
          options: [
            { id: 'opt-1', text: '7:00 AM — beat the heat', votes: optId === 'opt-1' ? 12 : 11 },
            { id: 'opt-2', text: '8:30 AM — sleep in a bit', votes: optId === 'opt-2' ? 8 : 7 },
          ],
        },
      });
    }],
    ['DELETE', /^\/api\/posts\/([^/]+)$/, () => json(200, { deleted: true })],
    ['GET', /^\/api\/posts\/([^/]+)$/, ({ url }) => {
      const m = /^\/api\/posts\/([^/]+)$/.exec(url.pathname);
      const id = m?.[1] ?? '';
      const found = [ownPost, ...posts].find((p) => p.id === id);
      if (!found) return json(404, { statusCode: 404, message: 'This post may have been removed or deleted.' });
      return json(200, { ...found, comments: commentsByPost[id] ?? [], commentsNextCursor: null });
    }],
    ['GET', /^\/api\/share\/post\/([^/]+)$/, ({ url }) => {
      const m = /^\/api\/share\/post\/([^/]+)$/.exec(url.pathname);
      const id = m?.[1] ?? '';
      const found = [ownPost, ...posts].find((p) => p.id === id);
      if (!found) return json(404, { statusCode: 404, message: 'Post not available' });
      return json(200, {
        available: true,
        post: {
          id: found.id,
          text: found.text,
          author: {
            username: found.author.username,
            displayName: found.author.displayName,
            avatarUrl: found.author.avatar,
          },
          communityName: found.community?.name ?? null,
          gallery: (found.media ?? []).map((item) => ({ url: item.url, width: item.width, height: item.height })),
          imageCount: (found.media ?? []).length,
          videoCount: 0,
          isPoll: Boolean(found.poll),
          pollOptions: found.poll ? found.poll.options.map((o) => o.text) : [],
          pollOptionCount: found.poll ? found.poll.options.length : 0,
        },
      });
    }],
    ['GET', /^\/api\/communities\/mine$/, () =>
      json(200, scenario === 'no-communities' || scenario === 'empty-feed' ? [] : communities)],
    ['GET', /^\/api\/users\/mention-search/, ({ url }) => {
      const q = (url.searchParams.get('q') ?? '').toLowerCase();
      const hits = people.filter((p) => !q || p.username.toLowerCase().includes(q) || p.displayName.toLowerCase().includes(q));
      return json(200, hits);
    }],
    ['POST', /^\/api\/reports$/, () => json(201, { id: 'rep-1', status: 'PENDING' })],
    ['GET', /^\/api\/users\/me$/, () => json(200, me)],
    ['GET', /^\/api\/notifications\/unread-count/, () => json(200, { count: 3 })],
    ['GET', /^\/api\/messages\/unread-count/, () => json(200, { count: 2 })],
    ['GET', /^\/api\/legal\/documents/, () => json(200, [])],
    // Sign-up. Addresses and names steer the answers: taken@… is registered,
    // blocked@… is on a refused domain, pending@… already has a code waiting;
    // the username "taken" is taken. The code 000000 is wrong, any other right.
    ['POST', /^\/api\/auth\/check-email$/, ({ body }) => {
      const email = String(body?.email ?? '');
      if (email.startsWith('taken@')) return json(200, { available: false, code: 'email_taken', reason: 'This email is already registered. Please sign in.' });
      if (email.startsWith('blocked@')) return json(200, { available: false, code: 'domain_not_allowed', reason: 'Please select your college first.' });
      return json(200, { available: true });
    }],
    ['POST', /^\/api\/auth\/check-username$/, ({ body }) =>
      String(body?.username ?? '') === 'taken' ? json(200, { available: false, reason: 'Username not available' }) : json(200, { available: true })],
    ['GET', /^\/api\/academics\/catalog$/, () => json(200, { courses: catalog })],
    ['POST', /^\/api\/auth\/signup$/, ({ body }) =>
      String(body?.email ?? '').startsWith('pending@')
        ? json(409, { statusCode: 409, message: 'A signup is already pending for this email.' })
        : json(201, { success: true })],
    ['POST', /^\/api\/auth\/signup\/resend$/, () => json(200, { success: true })],
    ['POST', /^\/auth\/v1\/verify$/, ({ body }) =>
      String(body?.token ?? '') === '000000'
        ? json(403, { code: 403, error_code: 'otp_expired', msg: 'Token has expired or is invalid' })
        : json(200, {
            access_token: 'mock-supabase-access', refresh_token: 'mock-supabase-refresh', token_type: 'bearer', expires_in: 3600,
            user: { id: me.id, email: String(body?.email ?? ''), user_metadata: {} },
          })],
    ['PATCH', /^\/api\/users\/me$/, ({ body }) => json(200, { ...me, ...(body ?? {}) })],
    ['POST', /^\/api\/users\/me\/profile-prompt\/later$/, () => json(200, { snoozed: true })],
    ['POST', /^\/api\/auth\/session\/adopt$/, session],
    ['POST', /^\/api\/auth\/events\/welcome$/, () => json(200, { success: true })],
    ['GET', /^\/api\/account\/reauth$/, () => json(200, { methods: ['password'] })],
    ['POST', /^\/api\/account\/reauth\/password$/, () => json(200, {
      reauthToken: 'mock-reauth-token',
      expiresAt: new Date(Date.now() + 300_000).toISOString(),
    })],
    ['POST', /^\/api\/account\/reauth\/code$/, () => json(200, {
      emailMasked: 'a***@example.test',
      expiresAt: new Date(Date.now() + 600_000).toISOString(),
      resendAvailableAt: new Date(Date.now() + 60_000).toISOString(),
    })],
    ['POST', /^\/api\/account\/reauth\/code\/verify$/, () => json(200, {
      reauthToken: 'mock-reauth-token',
      expiresAt: new Date(Date.now() + 300_000).toISOString(),
    })],
    ['GET', /^\/api\/account\/email$/, () => json(200, { email: me.email, pendingEmail: null, cooldownUntil: null })],
    ['POST', /^\/api\/account\/email\/otp$/, () => json(200, {
      emailMasked: 'p***@gmail.com',
      expiresAt: new Date(Date.now() + 600_000).toISOString(),
      resendAvailableAt: new Date(Date.now() + 60_000).toISOString(),
    })],
    ['POST', /^\/api\/account\/email\/verify$/, () => json(200, { email: 'personal@gmail.com' })],
    ['POST', /^\/api\/media\/presigned-url$/, () => json(200, {
      uploadUrl: '/api/media/direct-upload?key=avatars/mock.png',
      publicUrl: avatar('UP', '#5C47FA', '#7C6BFF'),
      key: 'avatars/mock.png',
      mediaId: 'm-mock',
      headers: {},
    })],
    ['PUT', /^\/api\/media\/direct-upload$/, () => json(200, { ok: true })],
    ['POST', /^\/api\/media\/confirm$/, () => json(200, { ok: true })],
    ['POST', /^\/api\/media\/upload$/, () => json(200, {
      publicUrl: avatar('UP', '#5C47FA', '#7C6BFF'),
      key: 'avatars/mock.png',
      mediaId: 'm-mock',
    })],
    ['POST', /^\/api\/media\/discard$/, () => json(200, { discarded: true })],
    // Password reset answers by address: nobody@… has no account, unsent@…
    // has one but the mail failed, slow@… is rate limited; anyone else is sent.
    ['POST', /^\/api\/auth\/request-password-reset$/, ({ body }) => {
      const email = String(body?.email ?? '');
      if (email.startsWith('nobody@')) return json(200, { exists: false });
      if (email.startsWith('unsent@')) return json(200, { exists: true, sent: false });
      if (email.startsWith('slow@')) return json(429, { statusCode: 429, message: 'Too many requests. Try again in 10 minutes.' });
      return json(200, { exists: true, sent: true });
    }],
  ];

  function handle({ method, url, postData }) {
    const u = new URL(url);
    const hit = routes.find(([m, re]) => m === method && re.test(u.pathname));
    requests.push(`${method} ${u.pathname}${u.search}${hit ? '' : '  (default)'}`);
    if (hit) return hit[2]({ url: u, body: postData ? safeJson(postData) : null });
    if (u.pathname.startsWith('/socket.io/')) return json(503, { message: 'no realtime in captures' });
    return method === 'GET' ? json(200, []) : json(200, {});
  }
  return { handle, requests };
}

function safeJson(text) {
  try {
    return JSON.parse(text);
  } catch {
    return null;
  }
}
