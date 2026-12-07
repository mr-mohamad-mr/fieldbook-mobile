# FieldBook Mobile: stages

| # | Stage | Status | Date | Tests |
|---|-------|--------|------|-------|
| 1 | Architecture + backend core (FastAPI, SQLAlchemy 2, Alembic, JWT, CRUD, pagination, job state machine) | done | 2026-12-07 | pytest: 60 passed, 0 failed |
| 2 | Offline sync engine + calendar conflict check | todo | | |
| 3 | Flutter frontend | todo | | |
| 4 | Full tests, seed, Docker, README, CI, MIT, publish | todo | | |

## Stage 1 notes
- backend/app: config, database, models (UUID ids, version, updated_at, soft delete on all tables), state_machine, security (bcrypt + PyJWT), routers auth/customers/services/jobs.
- Alembic migration 0001; `alembic check` reports no drift.
- Tenancy: every resource scoped by business_id; cross-tenant access returns 404.
- Test run: `cd backend && python -m pytest -q`.
- Tests use example.com addresses (email-validator rejects the .test TLD).
- Flutter SDK not yet tried (stage 3).
