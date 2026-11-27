#!/usr/bin/env python3
"""Write a Flutter flavour config (app/config/<flavour>.json) from a frontend env file.

The Flutter app reads its build-time configuration with
`--dart-define-from-file=config/<flavour>.json`. Every value in it is PUBLIC
(it is compiled into the binary, exactly like the web's VITE_ variables), so
only the public keys below are copied; anything else in the env file is
ignored. Values are never printed.

Never point a flavour at the other environment's file: `dev` and `playtest`
read the development env file, `prod` reads the production one (CLAUDE.md §2).

    python3 mobile/tool/config/make_config.py \
        --env-file frontend/.env.development --flavor dev \
        --out mobile/app/config/dev.json
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

# Flutter define name -> web env name.
KEYS = {
    "MEETIFYY_API_URL": "VITE_API_URL",
    "MEETIFYY_SITE_URL": "VITE_SITE_URL",
    "MEETIFYY_STORAGE_PUBLIC_URL": "VITE_STORAGE_PUBLIC_URL",
    "MEETIFYY_SUPABASE_URL": "VITE_SUPABASE_URL",
    "MEETIFYY_SUPABASE_ANON_KEY": "VITE_SUPABASE_ANON_KEY",
    # The owner chose to reuse the existing Android Sentry project (Q-04).
    "MEETIFYY_SENTRY_DSN": "VITE_SENTRY_ANDROID_DSN",
    "MEETIFYY_SENTRY_ENVIRONMENT": "VITE_SENTRY_ENVIRONMENT",
    "MEETIFYY_FACEBOOK_APP_ID": "VITE_FACEBOOK_APP_ID",
    "MEETIFYY_IDEMPOTENCY_KEYS": "VITE_IDEMPOTENCY_KEYS",
}

REQUIRED = ("MEETIFYY_API_URL", "MEETIFYY_SITE_URL", "MEETIFYY_SUPABASE_URL", "MEETIFYY_SUPABASE_ANON_KEY")

# The app's environment (AppConfig accepts exactly these two). Playtest is the
# development API in a store-signed build, so it is "development"; "playtest"
# here once made every closed-testing build stop at start-up (2.0.0 (3)).
FLAVOR_ENV = {"dev": "development", "playtest": "development", "prod": "production"}


def read_env(path: Path) -> dict[str, str]:
    values: dict[str, str] = {}
    for raw in path.read_text(encoding="utf-8").splitlines():
        line = raw.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        value = value.strip()
        if len(value) >= 2 and value[0] == value[-1] and value[0] in "'\"":
            value = value[1:-1]
        values[key.strip()] = value
    return values


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--env-file", type=Path, required=True)
    parser.add_argument("--flavor", choices=sorted(FLAVOR_ENV), required=True)
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()

    if args.flavor == "prod" and "production" not in args.env_file.name:
        print("error: the prod flavour must be built from the production env file", file=sys.stderr)
        return 1
    if args.flavor != "prod" and "production" in args.env_file.name:
        print("error: dev/playtest must never read the production env file", file=sys.stderr)
        return 1

    env = read_env(args.env_file)
    config: dict[str, str] = {"MEETIFYY_ENV": FLAVOR_ENV[args.flavor]}
    for define, web_key in KEYS.items():
        config[define] = env.get(web_key, "")
    if not config["MEETIFYY_IDEMPOTENCY_KEYS"]:
        config["MEETIFYY_IDEMPOTENCY_KEYS"] = "false"

    missing = [k for k in REQUIRED if not config[k]]
    if missing:
        print(f"error: {args.env_file} has no value for {', '.join(KEYS[k] for k in missing)}", file=sys.stderr)
        return 1
    if not config["MEETIFYY_API_URL"].startswith("https://"):
        print("error: the API URL must be https://", file=sys.stderr)
        return 1

    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text(json.dumps(config, indent=2) + "\n", encoding="utf-8")
    filled = sum(1 for v in config.values() if v)
    print(f"wrote {args.out} ({filled}/{len(config)} keys set; values not shown)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
