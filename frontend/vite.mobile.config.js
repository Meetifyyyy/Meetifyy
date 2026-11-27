/**
 * The mobile build target.
 *
 * Its job is defined as much by what it leaves out as by what it does, and each
 * omission is the structural half of a guard that would otherwise be a runtime
 * check somebody could get wrong.
 *
 *   NO vite-plugin-pwa. This is how blocker B4 is closed. The web gate for the
 *   service worker is a runtime condition, and it has already failed open once
 *   — `config/index.js` documents at length how a `VITE_APP_ENV` comparison
 *   registered a worker on the development deployment. A build that never
 *   contains the plugin cannot regress that way. It matters because a caching
 *   worker in a WebView can serve its copy of the DEPLOYED SITE instead of the
 *   app the store reviewed, and because iOS has no service worker support at
 *   all. CI greps `dist-mobile/` to prove it stayed out.
 *
 *   NO patchCspHashPlugin. That plugin rewrites `vercel.json` — two tracked
 *   files — from inside `closeBundle`. It is web-deploy configuration, and a
 *   mobile build touching it would be a mobile change altering the website's
 *   security headers. This is issue B11 confined rather than fixed.
 *
 *   NO SEO prerender, robots, sitemap or version stamp. Nothing crawls an app
 *   bundle, and there is no deployment for a version gate to compare against.
 *
 *   NO visualizer. It writes `stats.html` at a fixed path that the web build
 *   also writes, so running both would leave whichever ran last.
 *
 *   NO framer-motion chunk. Twelve files import it and nine of them are the
 *   marketing landing page, which mobile does not render. Omitting the manual
 *   chunk does not by itself exclude the library — nothing importing it is the
 *   thing that does — but it stops an empty vendor chunk being emitted, and it
 *   makes the intent visible if an import ever creeps in.
 *
 * `base` is '/', not './'. Capacitor serves `webDir` from the origin root, and
 * relative asset paths break a client-side router: from `/messages/abc`,
 * `./assets/x.js` resolves to `/messages/assets/x.js`.
 */
import { defineConfig } from 'vite';
import path from 'path';
import fs from 'node:fs';
import react from '@vitejs/plugin-react';
import { resolveCommitSha, sentrySourceMaps, sharedAliases, sharedCss, sharedOnWarn } from './vite.shared.js';
import { landscapePhoneMediaPostcss } from './src/mobile/landscapePhoneMedia.js';
import { safeAreaPostcss } from './src/mobile/safeAreaPostcss.js';

/**
 * Renames the built `index.mobile.html` to `index.html`.
 *
 * Vite names an HTML output after its input, and Capacitor's `webDir` is served
 * with `index.html` as the document root. Renaming the source file instead
 * would put two `index.html` files in the package and make which-config-builds-
 * which a matter of remembering.
 */
function emitAsIndexHtml() {
  return {
    name: 'meetifyy-mobile-index-name',
    apply: 'build',
    // On disk in `closeBundle`, not by rewriting `bundle` in `generateBundle`:
    // Vite emits the HTML document outside the normal Rollup asset graph, so
    // renaming the entry there silently does nothing — which is exactly what it
    // did on the first attempt, leaving `index.mobile.html` in the output and a
    // Capacitor shell that would have found no document at all.
    closeBundle() {
      const out = path.resolve(__dirname, 'dist-mobile');
      const built = path.join(out, 'index.mobile.html');
      if (!fs.existsSync(built)) {
        throw new Error('[mobile] index.mobile.html was not emitted — the entry name changed?');
      }
      fs.renameSync(built, path.join(out, 'index.html'));
    },
  };
}

/**
 * Drops the assets in `public/` that exist only for the website.
 *
 * Vite copies `publicDir` wholesale, which is right for the web build and wrong
 * here: the fifteen iOS PWA splash screens alone are 1.14 MB, and they exist so
 * Safari can draw a launch image for an installed web app. A native app's
 * splash is drawn by the platform from its own assets, so every one of those
 * bytes is carried to no purpose — against a budget where the whole bundle is
 * supposed to fit in a few megabytes.
 *
 * `robots.txt` and `version.json` go for the same reason: nothing crawls an app
 * bundle, and there is no deployment for a version gate to compare against.
 *
 * Deliberately an allowlist of things to REMOVE rather than of things to keep.
 * A new asset added to `public/` should appear in the app by default and be
 * excluded on purpose; the reverse would mean a missing image nobody can
 * explain.
 */
function dropWebOnlyPublicAssets() {
  // The browser-tab and install icons, too: a WebView draws no favicon and the
  // launcher icon comes from the native resources. `logo-192.png` stays — the
  // instant-match notification uses it.
  const ICONS = ['favicon.ico', 'favicon.png', 'logo.png', 'logo-512.png', 'logo-512-maskable.png', 'logo-192-maskable.png'];
  const WEB_ONLY = [/^splash\//, /^robots\.txt$/, /^sitemap\.xml$/, /^version\.json$/, /^og\//, ...ICONS.map((f) => new RegExp(`^${f.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}$`))];
  return {
    name: 'meetifyy-mobile-drop-web-assets',
    apply: 'build',
    generateBundle(_options, bundle) {
      for (const fileName of Object.keys(bundle)) {
        if (WEB_ONLY.some((re) => re.test(fileName))) delete bundle[fileName];
      }
      // The website's landing photos (~770 KB). They are imported by
      // EditorialLanding, which the app never renders, but Vite emits an
      // imported asset even when the module importing it is dropped. Removed
      // only while nothing that ships still names them, so a landing image the
      // app does start to use is kept.
      const shipped = Object.values(bundle)
        .map((o) => (o.type === 'chunk' ? o.code : typeof o.source === 'string' ? o.source : ''))
        .join('\n');
      for (const [fileName, out] of Object.entries(bundle)) {
        const fromLanding = out.type === 'asset'
          && (out.originalFileNames ?? []).some((f) => f.includes('features/auth/landing/assets/'));
        if (fromLanding && !shipped.includes(path.basename(fileName))) delete bundle[fileName];
      }
    },
    closeBundle() {
      // publicDir files are copied outside the bundle graph, so they have to be
      // removed from disk rather than from `bundle`.
      const out = path.resolve(__dirname, 'dist-mobile');
      for (const rel of ['splash', 'robots.txt', 'sitemap.xml', 'version.json', 'og', ...ICONS]) {
        fs.rmSync(path.join(out, rel), { recursive: true, force: true });
      }
    },
  };
}

/**
 * Serves `index.mobile.html` for the dev server on port 3001.
 *
 * In build mode, `rollupOptions.input` points at `index.mobile.html` and
 * `emitAsIndexHtml()` renames it to `index.html` in `dist-mobile/`.
 * In dev mode, Vite's SPA fallback serves the root `index.html` (the website)
 * by default. This middleware rewrites dev HTML requests so the dev server on
 * 3001 serves the mobile entry point (`src/mobile/main.jsx`) instead of
 * mounting the web client without `homeElement`.
 */
function serveMobileIndexHtml() {
  return {
    name: 'meetifyy-mobile-dev-entry',
    apply: 'serve',
    configureServer(server) {
      server.middlewares.use((req, res, next) => {
        const url = req.url || '/';
        const [pathname] = url.split('?');
        const isHtmlReq =
          req.headers.accept?.includes('text/html') ||
          pathname === '/' ||
          pathname === '/index.html';

        if (req.method === 'GET' && isHtmlReq) {
          if (
            pathname === '/' ||
            pathname === '/index.html' ||
            !pathname.slice(pathname.lastIndexOf('/')).includes('.')
          ) {
            const query = url.includes('?') ? url.slice(url.indexOf('?')) : '';
            req.url = '/index.mobile.html' + query;
          }
        }
        next();
      });
    },
  };
}

/**
 * The installed app's version for Sentry: `<versionName>+<commit>`.
 *
 * versionName alone is not enough — it is a hand-edited "1.0" in
 * android/app/build.gradle and does not change between builds — so the commit
 * the bundle was built from is appended. The SDK reports the release as
 * `meetifyy-android@<this>` (or meetifyy-ios@ on iOS), and source maps are
 * uploaded under exactly that name.
 */
function resolveAppVersion() {
  let versionName = '0.0.0';
  try {
    const gradle = fs.readFileSync(path.resolve(__dirname, 'android/app/build.gradle'), 'utf8');
    versionName = /versionName\s+"([^"]+)"/.exec(gradle)?.[1] || versionName;
  } catch {
    // No native project (a CI bundle check): the commit still identifies it.
  }
  const sha = resolveCommitSha().slice(0, 12);
  return sha ? `${versionName}+${sha}` : versionName;
}

const appVersion = resolveAppVersion();
// Source maps for the APK's JavaScript, uploaded under the Android release when
// the shell running the build has Sentry credentials, then removed from
// dist-mobile so they are never packed into the APK. The deploy environment is
// left unset: the mode (debug vs release APK) is decided by the caller.
const sentryMaps = sentrySourceMaps({
  projectEnv: 'SENTRY_PROJECT_ANDROID',
  release: `meetifyy-android@${appVersion}`,
  outDir: 'dist-mobile',
});

export default defineConfig({
  /**
   * The mobile bundle served in a desktop browser, for a quick look without
   * waiting on a Gradle build.
   *
   * Its own port, because the web dev server owns 3000 and the two are
   * genuinely different builds — this one has no landing page, no service
   * worker and the native API origin. Running both at once is the point: it is
   * how you see, side by side, that a change did not land on the wrong client.
   *
   * `open: false` because this starts alongside three other services and a
   * fourth browser tab opening by itself is a nuisance. `host: true` so a phone
   * on the same network can load it without an APK.
   *
   * NOT a substitute for the APK. A desktop browser has no Capacitor bridge, so
   * anything touching a plugin — secure storage, the back button — behaves
   * differently or throws here by design.
   */
  server: {
    port: Number.parseInt(process.env.VITE_MOBILE_DEV_PORT || '3001', 10),
    host: true,
    open: false,
  },

  /**
   * Marks this bundle as the mobile client.
   *
   * `shared/api/apiClient.js` reads it (through `config.client`) to choose the
   * native API origin instead of the browser one — without which every request
   * inside the WebView resolves to `localhost:4000`, because the web
   * implementation derives the backend host from `window.location`.
   *
   * Set here rather than in an env file so it cannot be forgotten: a mobile
   * build that did not carry it would look completely normal and fail only on
   * a device.
   */
  define: {
    'import.meta.env.VITE_CLIENT': JSON.stringify('mobile'),
    __MEETIFYY_APP_VERSION__: JSON.stringify(appVersion),
  },

  /**
   * Absolute, and set explicitly rather than left to Vite's default.
   *
   * It is already '/' by default, but the choice is load-bearing enough to be
   * visible: relative paths would break a client-side router, because from
   * `/messages/abc` an asset at `./assets/x.js` resolves to
   * `/messages/assets/x.js`. Capacitor serves `webDir` from the origin root, so
   * absolute is both correct and what the router needs.
   */
  base: '/',

  plugins: [
    react(),
    emitAsIndexHtml(),
    dropWebOnlyPublicAssets(),
    serveMobileIndexHtml(),
    // Last, so it sees the final chunks.
    ...sentryMaps.plugins,
  ],

  // The shared CSS pipeline, plus the rewrite that keeps a phone in landscape
  // on the mobile layout (see src/mobile/landscapePhoneMedia.js) and the one
  // that makes the bottom safe-area inset include the navigation bar the
  // WebView now runs underneath (see src/mobile/safeAreaPostcss.js).
  css: {
    ...sharedCss,
    postcss: {
      ...sharedCss.postcss,
      plugins: [...sharedCss.postcss.plugins, landscapePhoneMediaPostcss(), safeAreaPostcss()],
    },
  },

  resolve: {
    alias: {
      // First, so it wins over the generic `@shared` alias: the provider auth
      // client loads on first use in the app instead of in the entry chunk.
      // See src/mobile/supabaseFacade.js.
      '@shared/lib/supabase': path.resolve(__dirname, 'src/mobile/supabaseFacade.js'),
      ...sharedAliases(__dirname),
    },
  },

  build: {
    outDir: 'dist-mobile',
    sourcemap: sentryMaps.sourcemap,
    emptyOutDir: true,
    rollupOptions: {
      input: path.resolve(__dirname, 'index.mobile.html'),
      onwarn: sharedOnWarn,
      output: {
        manualChunks: {
          // Mirrors the web config, minus `vendor-framer`. framer-motion is
          // imported by twelve files and nine of them are the landing page,
          // which the app replaces with its own opening screen — so the chunk
          // would be near-empty here. Omitting it does not by itself exclude
          // the library; not importing it does.
          // Not `@tanstack/react-virtual`: only the feed and notification lists
          // use it, and in this chunk it was preloaded on every launch,
          // signed out included. It now travels with the screens that need it.
          'vendor-react': ['react', 'react-dom', 'react-router-dom', '@tanstack/react-query'],
          'vendor-emoji': ['emoji-mart', '@emoji-mart/react'],
          'vendor-icons': ['@hugeicons/react', '@hugeicons/core-free-icons', '@heroicons/react'],
          'vendor-zustand': ['zustand', 'immer'],
          // The Keystore plugin with its lazily registered Android half, in
          // one chunk the entry imports statically (src/mobile/main.jsx), so
          // the launch's credential read does not wait on two chunk fetches
          // behind Home's first render. See the comment there.
          'vendor-native': [
            '@aparajita/capacitor-secure-storage',
            '@aparajita/capacitor-secure-storage/dist/esm/native.js',
          ],
        },
      },
    },
    chunkSizeWarningLimit: 600,
  },

  /*
   * A dependency cache of its own.
   *
   * Vite defaults this to `node_modules/.vite`, and both configs run out of the
   * same `frontend/node_modules` — so the web and mobile dev servers were
   * optimising different dependency sets into the SAME `deps` directory. They
   * start together (`dev:services` runs FRONTEND and MOBILE under one
   * `concurrently`), each writes a `deps_temp_*` and renames it over `deps`,
   * and whichever finishes second wins. The loser's browser then requests
   * pre-bundled chunks that the directory no longer describes and gets
   * `504 Outdated Optimize Dep` and a forced full reload.
   *
   * The two genuinely have different dependency sets — this build has no PWA
   * plugin, no visualiser and no landing page, and it has the Capacitor plugins
   * the website does not — so sharing one cache was never going to be right.
   */
  cacheDir: 'node_modules/.vite-mobile',

  optimizeDeps: {
    /*
     * The mobile entry, and only it.
     *
     * `build.rollupOptions.input` below names this file too, but that only
     * applies to a build — the dev server's dependency scanner does not read it
     * and otherwise globs every `*.html` under the root. That root contains the
     * APK's own build outputs (`dist-mobile/`, the Capacitor-synced copies in
     * `android/` and `ios/`, Gradle's intermediates and reports), so the scan
     * was crawling stale copies of the bundle it is supposed to be producing.
     */
    entries: ['index.mobile.html'],
    include: [
      'react', 'react-dom', 'react-router-dom', '@tanstack/react-query',
      'zustand', 'immer', 'socket.io-client',
    ],
  },

  clearScreen: false,
});
