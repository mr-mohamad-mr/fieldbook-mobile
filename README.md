# FieldBook Mobile

Offline-first booking calendar and job tracker for appointment and field-service businesses. A Flutter app keeps working with no signal and syncs to a FastAPI backend when it is back online.

[![CI](https://github.com/mr-mohamad-mr/fieldbook-mobile/actions/workflows/ci.yml/badge.svg)](https://github.com/mr-mohamad-mr/fieldbook-mobile/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

## What it does

- **Booking calendar** with a day view and overlap warnings (cancelled jobs free their slot).
- **Customers and services** with local search and editing.
- **Job status flow**: `scheduled → en_route → in_progress → completed`, with `cancelled` from any active state. The backend enforces it; the app offers only legal moves.
- **Offline first**: every write lands in local SQLite and an outbox in one transaction. Sync is batched, idempotent and safe to retry.
- **Conflict handling**: last write wins by edit time, status changes arbitrated by the state machine, every conflict logged and visible in the app.

## Architecture

![FieldBook Mobile architecture: the Flutter UI writes through the Repository into local SQLite and an outbox in one transaction; the SyncEngine drains the outbox to POST /sync/push and pulls GET /sync/changes back into local SQLite; the FastAPI backend commits to its SQL database with a per-business seq counter.](docs/architecture/architecture.svg)

The phone never waits on the network: the UI writes through the `Repository`, which updates local SQLite and appends to the outbox in one transaction. When a connection is available the `SyncEngine` pushes the outbox in idempotent batches, then pulls everything after its `seq` cursor and applies it locally. The dashes in the diagram move in the direction data flows (static for viewers who prefer reduced motion). Source: [`docs/architecture/architecture.json`](docs/architecture/architecture.json), PNG: [`architecture.png`](docs/architecture/architecture.png).

## Repository layout

```
backend/                       FastAPI + SQLAlchemy 2 + Alembic (SQLite for dev), pytest suite
mobile/
  packages/fieldbook_core/     pure Dart: SQLite store, outbox, sync engine, HTTP client, calendar maths
  lib/                         Flutter UI + Riverpod state
  test/                        widget, provider and unit tests
docs/architecture/             architecture diagram (SVG, PNG, Fireworks JSON source)
docker-compose.yml             run the API in a container
.github/workflows/ci.yml       backend, Docker, Dart core and Flutter jobs, with coverage summaries
```

## Backend

```bash
cd backend
python -m venv .venv && . .venv/bin/activate
pip install -r requirements-dev.txt
alembic upgrade head
python -m app.seed                      # optional demo data
uvicorn app.main:app --reload
```

Interactive API docs: http://127.0.0.1:8000/docs. Demo login after seeding (local demo only): `demo@fieldbook.example.com` / `demo-password-123`. `python -m app.seed --reset` recreates the demo business.

Settings come from `FIELDBOOK_*` environment variables (or a `.env`):

| Variable | Default | Purpose |
|----------|---------|---------|
| `FIELDBOOK_DATABASE_URL` | `sqlite:///./fieldbook.db` | SQLAlchemy database URL |
| `FIELDBOOK_SECRET_KEY` | dev placeholder | JWT signing key; always override outside local development |
| `FIELDBOOK_ACCESS_TOKEN_MINUTES` | `60` | Access token lifetime |
| `FIELDBOOK_MAX_BODY_BYTES` | `2097152` (2 MiB) | Largest request body accepted; bigger bodies get `413` |
| `FIELDBOOK_DOCS_ENABLED` | `true` | Serve `/docs`, `/redoc` and `/openapi.json`; set `false` on a public deployment if the API should not be browsable |
| `FIELDBOOK_LOGIN_THROTTLE_ENABLED` | `true` | Failed-login throttling on or off |
| `FIELDBOOK_LOGIN_MAX_FAILURES_PER_ACCOUNT` | `5` | Failures per account inside the window |
| `FIELDBOOK_LOGIN_MAX_FAILURES_PER_IP` | `20` | Failures per client IP inside the window |
| `FIELDBOOK_LOGIN_WINDOW_SECONDS` | `900` | Sliding window length |

### Docker

```bash
export FIELDBOOK_SECRET_KEY=$(openssl rand -hex 32)
FIELDBOOK_SEED_DEMO=1 docker compose up --build
```

The image is a two-stage build: dependencies are installed into a virtual environment in a build stage, and the runtime stage copies only that environment and the app. It runs as the fixed non-root user `10001:10001` with the application files read-only to it, applies migrations on start, optionally loads the demo data, reports its state through a Docker health check, sends no `Server` header and stores SQLite in the `fieldbook-data` volume.

### API overview

| Area | Endpoints |
|------|-----------|
| Auth | `POST /auth/register`, `POST /auth/login`, `GET /auth/me` (JWT bearer) |
| CRUD (paginated, tenant-scoped) | `/customers`, `/services`, `/jobs`, `POST /jobs/{id}/status` |
| Calendar | `GET /calendar/conflicts`, `/calendar/agenda`, `/calendar/free-slots`; job create/update returns 409 with `conflicting_job_ids` unless `?allow_overlap=true` |
| Sync | `POST /sync/push` (≤100 idempotent mutations), `GET /sync/changes?since=&limit=`, `GET /sync/conflicts` |

### Sync design

- Every customer, service and job write is stamped with `seq`, a per-business gap-free counter, so clients resume from an integer cursor rather than timestamps. Deletes are soft and come back as tombstones.
- A cursor ahead of the server returns 409 `cursor_ahead`; the client wipes and resyncs.
- Each pushed mutation carries an idempotency key; the stored outcome is replayed on retry, and the same key with a different payload is refused.
- Stale edits (`base_version` behind) are resolved last-write-wins on the client edit time; ties go to the server; edits never resurrect a deleted row. Offline overlaps are accepted but reported.

### API hardening

Checked against the OWASP API Security Top 10:

- **Security headers** on every response: `X-Content-Type-Options: nosniff`, `X-Frame-Options: DENY`, `Referrer-Policy: no-referrer`, `Cross-Origin-Resource-Policy: same-origin`, `Cache-Control: no-store`, and `Content-Security-Policy: default-src 'none'; frame-ancestors 'none'` on everything except the docs pages (which load Swagger UI and ReDoc assets).
- **Bounded input**: request bodies over `FIELDBOOK_MAX_BODY_BYTES` get `413`; notes and descriptions are capped at 5000 characters, ids at 36, prices fit a 32-bit integer column. Registration rejects unknown IANA time zones and passwords over bcrypt's 72-byte limit with `422` rather than failing later.
- **Docs can be switched off** with `FIELDBOOK_DOCS_ENABLED=false`.
- The sync change feed is served by a composite `(business_id, seq)` index per table (migration `0003`), so each pull is one index range scan with no sort, whatever the size of other businesses' data.

### Sign-in security

- **Failed-login throttling.** Failures are counted in a sliding window per account (5 per 15 minutes) and per client IP (20 per 15 minutes). Past the limit, `POST /auth/login` answers `429` with `Retry-After` and does not check the password at all, so a locked-out guesser cannot keep the server busy hashing. Only failures count, and a successful sign-in clears that account's count. Tune with `FIELDBOOK_LOGIN_MAX_FAILURES_PER_ACCOUNT`, `FIELDBOOK_LOGIN_MAX_FAILURES_PER_IP`, `FIELDBOOK_LOGIN_WINDOW_SECONDS`, or turn it off with `FIELDBOOK_LOGIN_THROTTLE_ENABLED=false`.
- **No account probing by timing.** Sign-ins for unknown or deleted accounts still run bcrypt against a dummy hash, so the response time is the same as a wrong password.
- **Tokens must expire.** JWTs without `exp`, `iat` or `sub` are refused.
- The app shows how long to wait ("Try again in 14 minutes") from the server's `Retry-After`.
- Counters live in process memory, which suits the single-worker container here. Running several workers or hosts would need a shared store (for example Redis) for the limits to hold across them. The client IP is the direct peer; `X-Forwarded-For` is not trusted.

## Mobile

```bash
cd mobile
flutter create --platforms=android,ios --project-name fieldbook_mobile .   # once: generates platform folders
flutter pub get
flutter run
```

On first launch enter your backend URL (an Android emulator reaches the host at `http://10.0.2.2:8000`) and sign in.

## Tests

| Suite | Command | Count |
|-------|---------|-------|
| Backend | `cd backend && python -m pytest -q` | 241 |
| Dart core | `cd mobile/packages/fieldbook_core && dart test` | 129 (+6 live-backend integration with `FIELDBOOK_API_URL`) |
| Flutter app | `cd mobile && flutter test` | 55 (including 12 accessibility checks) |

All four CI jobs (backend, Docker, Dart core against a live backend, Flutter analyze and test) run on GitHub Actions. Each test job also measures line coverage and writes a per-file table to the run's summary page, with the raw report (`coverage.xml` / `lcov.info`) attached as an artifact; coverage is reported, not gated. Local equivalents: `python -m pytest --cov=app` and `dart run coverage:test_with_coverage`. The Flutter SDK does not run on the author's ARM development sandbox, so CI is where the Flutter app is verified.

## Built with skills

Agent skills used as references while building this, and what each one actually changed:

| Skill | Source | What it changed |
|-------|--------|-----------------|
| `api-security-review` | [owasp/secure-agent-playbook](https://github.com/owasp/secure-agent-playbook) | OWASP API Top 10 review: security headers and CSP, body size limit, input bounds, bcrypt length check, optional docs |
| `fastapi` | [fastapi/fastapi](https://github.com/fastapi/fastapi) | Login throttle routes and documented `429`; OpenAPI tags, licence info, `max_body_size`, typed responses |
| `python-testing-patterns` | [wshobson/agents](https://github.com/wshobson/agents) | Fixture isolation, parametrised and fake-clock tests for the throttle and `tests/test_api_hardening.py` |
| `sql-optimization-patterns` | [wshobson/agents](https://github.com/wshobson/agents) | Query-plan review of the sync feed; migration `0003` composite `(business_id, seq)` indexes, checked with `EXPLAIN QUERY PLAN` in `tests/test_sync_indexes.py` |
| `dart-add-unit-test` | [dart-lang/skills](https://github.com/dart-lang/skills) | Local database schema v2 (versioned migrations, customer-jobs index, WAL) and `test/local_db_schema_test.dart` |
| `dart-collect-coverage` | [dart-lang/skills](https://github.com/dart-lang/skills) | `coverage` dev dependency and `test_with_coverage` LCOV reports in CI |
| `docker-build-strategies` | [docker/skills](https://github.com/docker/skills) | Two-stage Dockerfile with cached dependency layer, fixed non-root user, OCI labels, exec-form health check |
| `github-actions-hardening` | [github/awesome-copilot](https://github.com/github/awesome-copilot) | Actions pinned to commit SHAs, `persist-credentials: false`, job timeouts, Docker non-root and header checks |
| `dependabot` | [github/awesome-copilot](https://github.com/github/awesome-copilot) | `.github/dependabot.yml` for pip, pub, Docker and Actions, grouped weekly updates |
| `accessibility-compliance` | [wshobson/agents](https://github.com/wshobson/agents) | WCAG fixes in the Flutter app: labels, live regions, a non-swipe delete action, 48 dp targets |
| `flutter-add-widget-test` | [flutter/agent-plugins](https://github.com/flutter/agent-plugins) | `mobile/test/accessibility_test.dart` (Material tap-target and label guidelines, semantics checks) |
| `changelog-automation` | [wshobson/agents](https://github.com/wshobson/agents) | [`CHANGELOG.md`](CHANGELOG.md) in Keep a Changelog format and Conventional Commit messages |
| `fireworks-tech-graph` | [yizhiyanhua-ai/fireworks-tech-graph](https://github.com/yizhiyanhua-ai/fireworks-tech-graph) | Architecture diagram: authored as Fireworks JSON, rendered, `check`ed and exported to PNG with its CLI |

See [`CHANGELOG.md`](CHANGELOG.md) for what changed in each release.

## Licence

MIT, © 2026 Mamad Mirza.
