# FieldBook Mobile: stages

| # | Stage | Status | Date | Tests |
|---|-------|--------|------|-------|
| 1 | Architecture + backend core (FastAPI, SQLAlchemy 2, Alembic, JWT, CRUD, pagination, job state machine) | done | 2026-12-07 | pytest: 60 passed, 0 failed |
| 2 | Offline sync engine + calendar conflict check | done | 2026-12-08 | pytest: 181 passed, 0 failed (60 from stage 1 + 121 new) |
| 3 | Flutter frontend (Riverpod UI + pure-Dart offline core) | done | 2026-12-09 | core: dart test 120 passed + 5 live-backend integration passed (125, 0 failed); backend pytest 181 passed; Flutter app tests written (41) but NOT run: flutter analyze/test pending CI |
| 4 | Full tests, seed, Docker, README, CI, MIT, publish | done | 2026-12-09 | backend pytest 187 passed (181 + 6 seed); Dart core 125 passed (120 + 5 live-backend); Flutter 41 passed in GitHub Actions; all 4 CI jobs green; published https://github.com/mr-mohamad-mr/fieldbook-mobile |
| 5 | Upgrade: login throttling + token hardening, CI coverage, architecture diagram, built-with skills | done | 2026-12-18 | backend pytest 211 passed (187 + 24); Dart core 123 unit + 6 live-backend = 129 passed (local and CI); Flutter 43 passed in CI (41 + 2); CI run 50382507161 all 4 jobs green |

## Stage 1 notes
- backend/app: config, database, models (UUID ids, version, updated_at, soft delete on all tables), state_machine, security (bcrypt + PyJWT), routers auth/customers/services/jobs.
- Alembic migration 0001; `alembic check` reports no drift.
- Tenancy: every resource scoped by business_id; cross-tenant access returns 404.
- Test run: `cd backend && python -m pytest -q`.
- Tests use example.com addresses (email-validator rejects the .test TLD).
- Flutter SDK not yet tried (stage 3).

## Stage 2 notes
- Change feed: every customer/service/job write is stamped with `seq`, a per-business gap-free counter (SQLAlchemy before_flush hook + `sync_counters` row read FOR UPDATE). `GET /sync/changes?since=&limit=` pages on it; soft-deleted rows come back as tombstones; a cursor ahead of the server returns 409 `cursor_ahead` (client must full-resync).
- `POST /sync/push`: batch of up to 100 mutations (create/update/delete/status), each atomic and idempotent per `idempotency_key` (stored outcome replayed; same key with a different payload is refused).
- Conflicts: `base_version` vs server version; stale edits resolved last-write-wins on `client_updated_at` (default: receipt time; ties go to server); edits never resurrect server-deleted rows; status changes arbitrated by the state machine; every conflict is logged and readable at `GET /sync/conflicts`.
- Calendar: half-open overlap check (cancelled/deleted jobs free the slot). REST create/update returns 409 with `conflicting_job_ids` unless `?allow_overlap=true`; sync accepts offline overlaps but reports them in `overlaps`. Extra endpoints: `/calendar/conflicts`, `/calendar/agenda` (business timezone), `/calendar/free-slots`.
- Alembic 0002 adds seq/sync tables and backfills seq for existing rows; `alembic check` clean; migration tests run upgrade, downgrade and backfill on a temp SQLite file.
- New tests by file: scheduling 19, calendar API 20, sync seq 6, sync changes 13, sync push 60, migrations 3 (121 total).

## Stage 3 notes
- Flutter SDK: the official tarball downloaded but is x86_64 and this sandbox is aarch64 (no arm64 Flutter build exists), so `flutter` cannot run here. Dart SDK (arm64) does run.
- Because of that the data layer lives in `mobile/packages/fieldbook_core` (pure Dart, `sqlite3` FFI): LocalDb (customers/services/jobs/outbox/cursor/conflict log), Repository (local-first writes, outbox folding, field-level update patches, overlap guard, state machine), SyncEngine (batched push, idempotent, rebase, pull with tombstones, cursor_ahead full resync, rejected -> refresh), HttpSyncApi/AuthApi, calendar maths. Fully verified here: `dart analyze` clean, `dart test` 120 passed (+5 integration tests skipped without a URL), and with FIELDBOOK_API_URL pointing at the real uvicorn backend 125 passed.
- Integration run found real semantics worth documenting: the server's last-write-wins is per mutation (client edit time vs server updated_at), so an edit older than the server copy loses whole; client sends only changed fields so newer edits merge.
- Flutter app (`mobile/lib`, Riverpod 2 Notifier API, calendar/customers/services/job detail/status flow/conflicts/login screens) and 41 tests (17 app flow, 9 format, 6 login, 9 providers) are written; `dart format` parses every file, format tests (9) were run in pure Dart. `flutter analyze`/`flutter test` have NOT been run: they run in GitHub Actions after the repo exists (stage 4 CI). Expect to fix small analyzer/test issues there.
- Platform folders (android/ios) not generated yet: README says `flutter create --platforms=android,ios .`; stage 4 should do this in CI/README.
- Sandbox tips: Dart at /workspace/sdk/dart-sdk/bin; `export PUB_CACHE=/workspace/sdk/pub LD_LIBRARY_PATH=/workspace/sdk/lib` (libsqlite3.so symlink); NO_PROXY=127.0.0.1 for local backend; backend venv needed `pip install uvicorn`.
- Stage 4 TODO: seed script, Dockerfile + compose, root README, CI (pytest; core dart test with `sudo apt-get install libsqlite3-dev`; flutter analyze/test), MIT licence, then publish.

## Stage 4 notes
- Added app/seed.py (`python -m app.seed [--reset]`), Dockerfile + entrypoint (migrate, optional seed), docker-compose.yml, CI (backend, docker, core, flutter), MIT, README.
- First CI run found real issues in the unverified Flutter code (unused import, braces lints, duplicate FAB hero tags, test fake server echoing partial records, a test tapping a covered banner); all fixed. `flutter analyze --no-fatal-infos` is used because the newest Flutter emits an SDK deprecation info on material.dart.
- Docker image built and answered /health in CI (no Docker in the sandbox).
- Topics set via browser (API app lacks permission); repo created via browser too.

## Stage 5 notes (2026-12-18)
- Skills (from the agent-skills-index): fireworks-tech-graph (yizhiyanhua-ai/fireworks-tech-graph), fastapi (fastapi/fastapi), python-testing-patterns (wshobson/agents), dart-collect-coverage (dart-lang/skills). Listed in README "Built with skills".
- Auth: app/ratelimit.py FailureLimiter (sliding window, in-memory, per account 5/15 min + per IP 20/15 min, 429 + Retry-After before bcrypt, success resets account); dummy bcrypt hash for unknown/deleted users; JWT requires exp/iat/sub. Settings FIELDBOOK_LOGIN_*. conftest autouse fixture resets limiters. Integration test locks its own account, so it runs last.
- Dart core: ApiException.retryAfter / isRateLimited, parseRetryAfter(); app login screen shows throttledMessage().
- CI: pytest-cov (branch) summary + coverage.xml artifact (backend 97% in CI), core runs `dart run coverage:test_with_coverage` (needs NO_PROXY=127.0.0.1 locally for the VM service), flutter test --coverage; .github/scripts/lcov_summary.py writes tables to the job summary. Concurrency cancel, read-only permissions, pub cache.
- Diagram: docs/architecture/architecture.{json,svg,png}; rendered with fireworks CLI (check passes); animation is a CSS dash flow added after render (GIF route needs Puppeteer/Chromium, not available in the sandbox).
- Sandbox: full backend suite exceeds the 120 s shell limit; run it in file batches.
- Commits: 03e6c84 feat(auth), 1be3948 ci, 8e94931 docs.

## Stage 6 notes (2026-12-19): skills pass 2, release 1.1.0
- Skills applied (each changed code, tests or config; full table in README "Built with skills"): api-security-review, fastapi, python-testing-patterns, sql-optimization-patterns, dart-add-unit-test, docker-build-strategies, github-actions-hardening, dependabot, accessibility-compliance, flutter-add-widget-test, changelog-automation.
- Backend: security headers + CSP middleware, `FIELDBOOK_MAX_BODY_BYTES` (413), `FIELDBOOK_DOCS_ENABLED`, input bounds, IANA time zone and bcrypt 72-byte checks, OpenAPI tags (tests/test_api_hardening.py, 23). Migration 0003 replaces seq-only indexes with (business_id, seq); EXPLAIN QUERY PLAN tests (tests/test_sync_indexes.py, 7).
- Dart core: LocalDb schema v2 (versioned migrations in one transaction, jobs_customer_start index, WAL for files, explain()) (test/local_db_schema_test.dart, 6).
- Docker: two-stage build, user 10001:10001, read-only app files, no Server header. CI: SHA-pinned actions, persist-credentials false, timeouts, Docker non-root/health/header checks. Dependabot for pip, pub, docker, actions.
- Flutter a11y fixes + mobile/test/accessibility_test.dart (12): written here, verified only in CI (no Flutter on this aarch64 sandbox). loginApp helper moved to test_helpers.dart.
- Local results: pytest 241 (run in file batches), Dart core 129, 135 with a live backend (needs proxy variables unset / NO_PROXY=127.0.0.1). CHANGELOG.md added; versions 1.1.0.
