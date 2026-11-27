// Sentry first: it instruments http, express and the database driver by
// patching them as they load, so it must run before anything imports them.
import './instrument';
import { NestFactory } from '@nestjs/core';
import type { NestExpressApplication } from '@nestjs/platform-express';
import { config } from './config';
import { AppModule } from './app.module';
import { ValidationPipe, Logger as NestLogger } from '@nestjs/common';
import helmet from 'helmet';
import type { NextFunction, Request, Response } from 'express';
import { HttpExceptionFilter } from './common/filters/http-exception.filter';
import { GLOBAL_VALIDATION_PIPE_OPTIONS } from './common/validation/global-validation-pipe.options';
import { ErrorLogRecorder } from './observability/error-log.recorder';
import cookieParser from 'cookie-parser';
import compression from 'compression';
import { Logger } from 'nestjs-pino';
import { originMatchesPattern } from './config/origin-pattern';
import {
  ORIGIN_AUTH_HEADER,
  isOriginAuthExempt,
  isOriginAuthorized,
} from './common/security/origin-auth';
import { requestContextMiddleware } from './common/request-context/request-context';

async function bootstrap() {
  const app = await NestFactory.create<NestExpressApplication>(AppModule);

  // How many reverse proxies sit in front of Express.
  //
  // This is what makes `req.ip` mean "the client" instead of "whatever spoke to
  // us last". Set to a NUMBER, never `true`: `true` tells Express to trust the
  // whole X-Forwarded-For chain, which means trusting the entries the caller
  // wrote, and that is the hole this closes. With a hop count, Express walks
  // the header from the right — the end our own infrastructure appends to — and
  // skips exactly that many trusted proxies.
  //
  // Until this was set, every IP-keyed rate limit counted the proxy's address,
  // so all traffic shared one bucket. See config/rate-limit.config.ts.
  app.set('trust proxy', config.rateLimit.trustProxyHops);

  // Refuse anything that did not come through our Cloudflare zone. Runs before
  // every other middleware so a refused request costs nothing. Off unless
  // ORIGIN_AUTH_SECRET is set. Socket.IO never reaches Express middleware and
  // applies the same check in the gateway's `allowRequest`.
  const { originAuthSecret } = config.app.security;
  if (originAuthSecret) {
    app.use((req: Request, res: Response, next: NextFunction) => {
      if (
        isOriginAuthExempt(req.path) ||
        isOriginAuthorized(req.headers[ORIGIN_AUTH_HEADER], originAuthSecret)
      ) {
        next();
        return;
      }
      res.status(403).json({ statusCode: 403, message: 'Forbidden' });
    });
  }

  // Opens the per-request database counters (queries, time) that the access
  // log reports. Right after the origin check (a refused request opens nothing),
  // and before everything else, so the guards' own queries are counted too. The
  // Server-Timing header is a development aid and stays off in production.
  app.use(requestContextMiddleware({ serverTiming: !config.app.isProduction }));

  // Normalize double slashes in incoming request URLs
  app.use((req: Request, _res: Response, next: NextFunction) => {
    if (req.url && req.url.startsWith('//')) {
      req.url = req.url.replace(/^\/+/, '/');
    }
    next();
  });

  // Response compression — reduces JSON payload size by 60-80%
  // Threshold: only compress responses > 1KB (avoids overhead on tiny responses)
  app.use(compression({ level: 6, threshold: 1024 }));

  app.useLogger(app.get(Logger));
  app.enableShutdownHooks();

  // Every allowed origin comes from configuration — FRONTEND_URL, ADMIN_URL and
  // CORS_ORIGINS. Adding a preview domain is an environment change, never a
  // code change.
  const {
    origins: configuredCorsOrigins,
    originPatterns,
    allowLocalNetwork,
    maxAge: corsMaxAge,
  } = config.app.cors;

  // Security headers. CSP and HSTS default to production-only: CSP off in dev so
  // LAN access from other devices works without pre-listing every local IP, and
  // HSTS off because it can pin a browser session to HTTPS and break local
  // http:// connections. Both are overridable per environment.
  // CSP sources are additive: 'self' plus whatever the environment declares.
  // A new CDN or media host is a CSP_*_SRC change, not a deploy of new source.
  const { security } = config.app;
  app.use(
    helmet({
      crossOriginResourcePolicy: { policy: 'cross-origin' },
      crossOriginOpenerPolicy: { policy: 'unsafe-none' },
      contentSecurityPolicy: security.cspEnabled
        ? {
            directives: {
              defaultSrc: ["'self'"],
              scriptSrc: ["'self'", ...security.cspScriptSrc],
              workerSrc: ["'self'", 'blob:', ...security.cspScriptSrc],
              styleSrc: ["'self'", "'unsafe-inline'", ...security.cspStyleSrc],
              fontSrc: ["'self'", ...security.cspFontSrc],
              imgSrc: ["'self'", 'data:', 'blob:', ...security.cspImgSrc],
              connectSrc: [
                "'self'",
                ...security.cspConnectSrc,
                ...configuredCorsOrigins,
              ],
            },
          }
        : false,
      hsts: security.hstsEnabled
        ? {
            maxAge: 31536000,
            includeSubDomains: true,
            preload: true,
          }
        : false,
    }),
  );

  app.use(cookieParser());

  // Enable CORS
  app.enableCors({
    origin: (
      origin: string | undefined,
      callback: (err: Error | null, allow?: boolean | string) => void,
    ) => {
      if (!origin) return callback(null, true);
      // Localhost / LAN origins are trusted only where the environment says so.
      // `allowLocalNetwork` is forced off in production, so a prod API can never
      // treat a developer's machine as a same-trust origin.
      const isLocalNetworkOrigin =
        allowLocalNetwork &&
        /^https?:\/\/(localhost|127\.0\.0\.1|192\.168\.\d+\.\d+|10\.\d+\.\d+\.\d+|100\.\d+\.\d+\.\d+|172\.(?:1[6-9]|2[0-9]|3[0-1])\.\d+\.\d+)(:\d+)?$/i.test(
          origin,
        );

      // Wildcard entries (from CORS_ORIGIN_PATTERNS or a starred CORS_ORIGINS
      // entry) let a deployment allow its own preview domains without listing
      // each one.
      const matchesPattern = (allowed: string) =>
        originMatchesPattern(allowed, origin);

      const isAllowed =
        configuredCorsOrigins.includes(origin) ||
        isLocalNetworkOrigin ||
        originPatterns.some(matchesPattern) ||
        configuredCorsOrigins.some(matchesPattern);

      if (isAllowed) {
        callback(null, origin);
      } else {
        callback(null, false);
      }
    },
    credentials: true,
    methods: ['GET', 'POST', 'PATCH', 'PUT', 'DELETE', 'OPTIONS'],
    // `x-session-id` is what makes the installed app's bearer token revocable;
    // it is an explicit allow-list, so a header missing here is stripped by the
    // preflight and the guard never sees it. See USER_SESSION_ID_HEADER.
    allowedHeaders: [
      'Content-Type',
      'Authorization',
      'x-csrf-token',
      'x-session-id',
      // Makes a retried write return the first result instead of running
      // again (IdempotencyInterceptor). Accepted ahead of the clients sending
      // it: they only do once VITE_IDEMPOTENCY_KEYS is on, because a header
      // this list rejects fails the whole request at preflight.
      'Idempotency-Key',
      // Sentry distributed tracing. Accepted ahead of the clients sending them:
      // the web/app only propagate trace headers once this is deployed
      // everywhere (VITE_SENTRY_PROPAGATE_TRACES), since a preflight that
      // rejects a header fails the whole request. See docs/OBSERVABILITY.md.
      'sentry-trace',
      'baggage',
    ],
    // Emits Access-Control-Max-Age. Every request here carries an
    // Authorization header, so every one of them is preceded by an OPTIONS
    // preflight; with no max-age that preflight is uncacheable and the round
    // trip is paid twice for each call. See config.app.cors.maxAge.
    maxAge: corsMaxAge,
    // A preflight is answered here and must not continue into the router:
    // the OPTIONS request carries no auth, so letting it fall through means a
    // guard rejecting it with a 401 that the browser reads as "CORS failed".
    preflightContinue: false,
    optionsSuccessStatus: 204,
  });

  // Global validation pipe
  app.useGlobalPipes(new ValidationPipe(GLOBAL_VALIDATION_PIPE_OPTIONS));

  // Global Exception Filter
  // The recorder is resolved from the container and handed over, because this
  // filter is constructed by hand rather than registered as APP_FILTER.
  // ObservabilityModule is @Global, so this needs no import wiring.
  app.useGlobalFilters(new HttpExceptionFilter(app.get(ErrorLogRecorder)));

  const { port, host } = config.app;
  await app.listen(port, host);

  const server = app.getHttpServer();
  server.keepAliveTimeout = 65000;
  server.headersTimeout = 66000;

  const logger = new NestLogger('Bootstrap');

  logger.log(`
===============================
 ${config.app.name} Backend
===============================

Environment   ${config.env}
Host          ${host}:${port}
Version       ${config.app.version}
Frontend      ${config.app.frontendUrl}
API base      ${config.app.apiBaseUrl || `(derived at request time)`}

Database      [OK] PostgreSQL
Redis         [OK] ${config.redis.url ? 'Connected' : `${config.redis.host}:${config.redis.port}`}
Rate limits   [OK] ${config.rateLimit.mode} (policy v${config.rateLimit.policyVersion}, trust proxy hops: ${config.rateLimit.trustProxyHops})
Socket.IO     [OK] Running
BullMQ        [OK] Running
Storage       [OK] ${config.storage.provider}
Mail          [OK] ${config.email.driver}
Supabase      [OK] Connected

Ready in ${process.uptime().toFixed(2)}s
===============================`);
}

// A rejection here is the process failing to start. Left floating it surfaced
// as an unhandled rejection, which reports the failure without the context of
// what was being attempted and, under Node's default, tears the process down
// on its own terms rather than ours.
bootstrap().catch((err) => {
  console.error('Failed to start Meetifyy API', err);
  process.exit(1);
});
