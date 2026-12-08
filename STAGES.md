# FieldBook Mobile: stages

| # | Stage | Status | Date | Tests |
|---|-------|--------|------|-------|
| 1 | Architecture + backend core (FastAPI, SQLAlchemy 2, Alembic, JWT, CRUD, pagination, job state machine) | done | 2026-12-07 | pytest: 60 passed, 0 failed |
| 2 | Offline sync engine + calendar conflict check | done | 2026-12-08 | pytest: 181 passed, 0 failed (60 from stage 1 + 121 new) |
| 3 | Flutter frontend | todo | | |
| 4 | Full tests, seed, Docker, README, CI, MIT, publish | todo | | |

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
