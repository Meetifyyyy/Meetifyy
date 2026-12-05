/**
 * Puts the landing page and the legal pages into their own HTML files.
 *
 * Everything else on the site waits for the app's JavaScript and the session
 * check. These pages are the same for every signed-out visitor, so they are
 * rendered here once, with the components the app itself uses, and are on
 * screen as soon as the HTML is, which carries the styles they use. The app then draws the
 * same page and takes over (src/shared/lib/staticPage.js).
 *
 * Called by prerender-seo.mjs, after `vite build`. A page that cannot be
 * rendered, or that names a file the build did not produce, fails the build.
 */
import { existsSync, mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import react from '@vitejs/plugin-react';
import postcss from 'postcss';
import { build } from 'vite';
import { sharedAliases, sharedCss, sharedOnWarn } from '../vite.shared.js';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const distDir = join(root, 'dist');

/** What a signed-out visitor's page needs from these, which need a browser. */
const STUBS = {
  '/context/AuthContext': 'export const useAuth = () => ({ isLoggedIn: false, loading: false, currentUser: null });',
  '/api/apiClient': 'export const apiClient = {}; export const legalApi = {};',
  '/routes/authRoutes': 'export const warmAuthScreens = () => {};',
  '/info/infoRoutes': 'export const LegalPage = null; export const warmInfoPage = () => {};',
};

const stubs = {
  name: 'meetifyy-prerender-stubs',
  enforce: 'pre',
  resolveId(source) {
    const name = Object.keys(STUBS).find((end) => source.endsWith(end));
    return name ? `\0stub:${name}` : null;
  },
  load(id) {
    return id.startsWith('\0stub:') ? STUBS[id.slice(6)] : null;
  },
};

/** The stylesheets a module's chunk needs, its imports' first. */
function chunkFiles(manifest, key, seen = new Set()) {
  if (seen.has(key) || manifest[key]?.isEntry) return [];
  seen.add(key);
  const chunk = manifest[key];
  if (!chunk) throw new Error(`[prerender] ${key} is not in the build manifest`);
  return [
    ...(chunk.imports ?? []).flatMap((next) => chunkFiles(manifest, next, seen)),
    { js: chunk.file, css: chunk.css ?? [] },
  ];
}

/**
 * The part of the site's styles that `markup` uses, to go in its <head>. The
 * full stylesheets follow in the body, where they hold nothing up. Selectors
 * are matched by name only, so this can keep too much but never too little.
 */
function usedStyles(css, markup) {
  const names = (re) => new Set([...markup.matchAll(re)].flatMap((m) => m[1].split(/\s+/)));
  const classes = names(/ class="([^"]+)"/g);
  const ids = names(/ id="([^"]+)"/g).add('root');
  const tags = names(/<([a-z][a-z0-9]*)/g).add('html').add('body');
  const used = (selector) => {
    if (selector.includes('[data-theme="dark"]') || selector.includes("[data-theme='dark']") || selector.includes('[data-theme=dark]')) return false;
    const plain = selector.replace(/:(?:not|is|where|has)\((?:[^()]|\([^()]*\))*\)/g, '').replace(/\[[^\]]*\]/g, '');
    const every = (re, set) => [...plain.matchAll(re)].every((m) => set.has(m[1].replace(/\\/g, '')));
    return every(/\.((?:[\w-]|\\.)+)/g, classes)
      && every(/#([\w-]+)/g, ids)
      && every(/(?:^|[\s>+~])([a-z][a-z0-9]*)/g, tags);
  };
  const sheet = postcss.parse(css);
  sheet.walkComments((comment) => { comment.remove(); });
  sheet.walkRules((rule) => {
    if (/keyframes$/.test(rule.parent.name ?? '')) return;
    const keep = rule.selectors.filter(used);
    if (keep.length) rule.selectors = keep;
    else rule.remove();
  });
  const text = sheet.toString();
  sheet.walkAtRules(/keyframes$/, (frames) => {
    if (text.split(frames.params).length < 3) frames.remove();
  });
  sheet.walkAtRules(/^(media|supports|layer|container)$/, (at) => {
    if (at.nodes && !at.nodes.length) at.remove();
  });
  return sheet.toString();
}

/**
 * The app's config refuses to load without these, and a CI build has none of
 * them: it is checked, never deployed. The public pages draw no data, so a
 * build without them gets addresses that cannot be reached, and a page that
 * shows one fails the build (below).
 */
const PLACEHOLDER = 'https://prerender.invalid';
const REQUIRED_ENV = {
  VITE_API_URL: PLACEHOLDER,
  VITE_SUPABASE_URL: PLACEHOLDER,
  VITE_SUPABASE_ANON_KEY: 'prerender-placeholder',
};

/** @returns {Promise<(path: string, html: string) => string>} */
export async function pagePrerenderer(mode = 'production') {
  const manifestPath = join(distDir, '.vite', 'manifest.json');
  const manifest = JSON.parse(readFileSync(manifestPath, 'utf8'));
  rmSync(dirname(manifestPath), { recursive: true });

  const outDir = mkdtempSync(join(root, 'node_modules', '.prerender-'));
  let pages;
  const filled = Object.keys(REQUIRED_ENV).filter((key) => !process.env[key]);
  for (const key of filled) process.env[key] = REQUIRED_ENV[key];
  try {
    await build({
      root,
      mode,
      configFile: false,
      logLevel: 'warn',
      plugins: [stubs, react()],
      resolve: { alias: sharedAliases(root) },
      css: sharedCss,
      build: {
        ssr: 'src/prerender/publicPages.jsx',
        outDir,
        emptyOutDir: true,
        copyPublicDir: false,
        rollupOptions: { onwarn: sharedOnWarn, output: { entryFileNames: 'pages.mjs' } },
      },
    });
    pages = await import(pathToFileURL(join(outDir, 'pages.mjs')).href);
  } finally {
    rmSync(outDir, { recursive: true, force: true });
    for (const key of filled) delete process.env[key];
  }

  return (path, html) => {
    const page = pages.PAGES[path];
    if (!page) return html;
    // Pictures further down wait for the app, so they do not slow it down.
    const markup = pages
      .renderPage(path)
      .replace(/<img src="[^"]*"(?=[^>]* loading="lazy")/g, '<img src="data:image/gif;base64,R0lGODlhAQABAAAAACH5BAEKAAEALAAAAAABAAEAAAICTAEAOw=="');
    if (filled.some((key) => markup.includes(REQUIRED_ENV[key]))) {
      throw new Error(`[prerender] ${path} shows a placeholder for ${filled.join(', ')}`);
    }
    for (const [, file] of markup.matchAll(/(?:src="|url\()(\/assets\/[^")&]+)/g)) {
      if (!existsSync(join(distDir, file))) throw new Error(`[prerender] ${path} uses ${file}, which the build did not produce`);
    }

    const rootTag = '<div id="root"></div>';
    if (!html.includes(rootTag)) throw new Error('[prerender] index.html has no empty #root');

    const files = chunkFiles(manifest, page.module);
    const siteSheets = html.match(/<link rel="stylesheet"[^>]*>\n?/g) ?? [];
    const sheets = [
      ...siteSheets.map((tag) => /href="\/([^"]+)"/.exec(tag)[1]),
      ...new Set(files.flatMap((f) => f.css)),
    ];
    const styles = usedStyles(sheets.map((f) => readFileSync(join(distDir, f), 'utf8')).join('\n'), markup);
    // Until the app takes over, the document scrolls and #root waits.
    const rules =
      'html:not([data-visitor]) #static-page,html[data-visitor] #launch-shell,html[data-visitor] #root{display:none!important}' +
      `html[data-visitor],html[data-visitor] body{height:auto!important;overflow:visible!important;background:${page.background}!important}`;
    const links = sheets.map((f) => `<link rel="stylesheet" crossorigin href="/${f}">`).join('\n');
    const preloads = [...new Set(files.map((f) => `<link rel="modulepreload" crossorigin href="/${f.js}">`))]
      .filter((tag) => !html.includes(tag))
      .join('\n');

    return siteSheets
      .reduce((doc, tag) => doc.replace(tag, ''), html)
      .replace('/fonts/changaone-400-normal-15.woff2', page.font ?? '$&')
      .replace('</head>', () => `${preloads}\n<style>${styles}</style>\n<style id="static-page-style">${rules}</style>\n</head>`)
      .replace(rootTag, () => `<div id="static-page">${markup}</div>\n${links}\n${rootTag}`)
  };
}
