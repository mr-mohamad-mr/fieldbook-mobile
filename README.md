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

Settings come from `FIELDBOOK_*` environment variables (or a `.env`): `DATABASE_URL`, `SECRET_KEY` (always override outside local development), `ACCESS_TOKEN_MINUTES`.

### Docker

```bash
export FIELDBOOK_SECRET_KEY=$(openssl rand -hex 32)
FIELDBOOK_SEED_DEMO=1 docker compose up --build
```

The container applies migrations on start, optionally loads the demo data, runs as a non-root user and stores SQLite in the `fieldbook-data` volume.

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
| Backend | `cd backend && python -m pytest -q` | 211 |
| Dart core | `cd mobile/packages/fieldbook_core && dart test` | 123 (+6 live-backend integration with `FIELDBOOK_API_URL`) |
| Flutter app | `cd mobile && flutter test` | 43 |

All four CI jobs (backend, Docker, Dart core against a live backend, Flutter analyze and test) run on GitHub Actions. Each test job also measures line coverage and writes a per-file table to the run's summary page, with the raw report (`coverage.xml` / `lcov.info`) attached as an artifact; coverage is reported, not gated. Local equivalents: `python -m pytest --cov=app` and `dart run coverage:test_with_coverage`. The Flutter SDK does not run on the author's ARM development sandbox, so CI is where the Flutter app is verified.

## Built with skills

Agent skills used as references for this round of work:

| Skill | Source | Used for |
|-------|--------|----------|
| `fireworks-tech-graph` | [yizhiyanhua-ai/fireworks-tech-graph](https://github.com/yizhiyanhua-ai/fireworks-tech-graph) | Architecture diagram: authored as Fireworks JSON, rendered, `check`ed and exported to PNG with its CLI |
| `fastapi` | [fastapi/fastapi](https://github.com/fastapi/fastapi) | Route and dependency conventions for the login throttle, documented 429 response |
| `python-testing-patterns` | [wshobson/agents](https://github.com/wshobson/agents) | Fixture-based isolation (auto-reset limiter), parametrised and fake-clock tests |
| `dart-collect-coverage` | [dart-lang/skills](https://github.com/dart-lang/skills) | `coverage` dev dependency and `test_with_coverage` LCOV reports in CI |

## Licence

MIT, © 2026 Mamad Mirza.
