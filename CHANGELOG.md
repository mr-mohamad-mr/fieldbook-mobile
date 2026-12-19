# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).
Commit messages follow [Conventional Commits](https://www.conventionalcommits.org/en/v1.0.0/).

## [Unreleased]

## [1.1.0] - 2026-12-19

### Added

- Failed-login throttling: a sliding window per account (5 failures per 15 minutes) and per client IP (20 per 15 minutes). `POST /auth/login` answers `429` with `Retry-After` without checking the password, and the app shows how long to wait. Tunable with `FIELDBOOK_LOGIN_*` settings.
- Security headers on every API response (`X-Content-Type-Options`, `X-Frame-Options`, `Referrer-Policy`, `Cross-Origin-Resource-Policy`, `Cache-Control: no-store`) and a `Content-Security-Policy` on everything except the interactive docs pages.
- Request body limit (`FIELDBOOK_MAX_BODY_BYTES`, default 2 MiB) answered with `413`, and `FIELDBOOK_DOCS_ENABLED` to switch off `/docs`, `/redoc` and `/openapi.json` on a public deployment.
- OpenAPI tag descriptions, licence info and a typed `/health` response.
- Alembic migration `0003`: composite `(business_id, seq)` indexes for the sync change feed on customers, services and jobs, replacing the unusable seq-only indexes.
- Dart core local database schema v2: an index for a customer's jobs, versioned migrations in one transaction, write-ahead logging for on-disk databases, and an `explain()` helper for query-plan tests.
- Accessibility in the Flutter app: tooltips on icon-only buttons, a readable time span per job, a spoken day picker, the sync banner as a button and live region (offline state spoken, not only shown in orange), a live-region sign-in error, decorative icons hidden from screen readers, a screen-reader "Delete" action on services, and 48 dp touch targets. Checked by `mobile/test/accessibility_test.dart` against Material's tap-target and label guidelines.
- Dependabot for pip, pub (app and core package), Docker and GitHub Actions, weekly, minor and patch updates grouped.
- CI coverage summaries per job with the raw reports as artifacts, a pub cache, and cancellation of superseded runs.
- Animated architecture diagram (SVG, PNG and Fireworks JSON source).
- This changelog.

### Changed

- API input bounds: notes and descriptions capped at 5000 characters, prices inside a 32-bit integer, ids at 36 characters, login passwords at 128 characters; registration rejects unknown IANA time zones and passwords over bcrypt's 72-byte limit with `422` instead of a `500`.
- Sign-ins for unknown accounts run bcrypt against a dummy hash, so response time does not reveal whether an account exists; JWTs without `exp`, `iat` or `sub` are refused.
- Docker image: two-stage build (dependencies in a virtual environment, cached apart from the source), fixed non-root user `10001:10001`, read-only application files, exec-form health check, OCI labels, and no `Server` header.
- CI hardened: every action pinned to a full commit SHA, `persist-credentials: false` on checkout, job timeouts, and Docker checks for the non-root user, the container health check and the security headers.
- FastAPI minimum raised to 0.164; API version reported as 1.1.0. App and core package versions bumped to 1.1.0.

## [1.0.0] - 2026-12-09

### Added

- FastAPI backend with JWT auth, tenant-scoped and paginated customers, services and jobs, and a job status state machine (`scheduled → en_route → in_progress → completed`, `cancelled` from any active state).
- Calendar endpoints: conflicts, agenda in the business time zone and free slots; overlapping bookings refused with `409` unless explicitly allowed.
- Offline sync engine: idempotent batched `POST /sync/push`, per-business gap-free `seq` cursor on `GET /sync/changes`, soft deletes as tombstones, last-write-wins conflict resolution and a conflict log.
- Pure Dart core package: SQLite store, outbox, sync engine, HTTP client and calendar maths.
- Flutter app with Riverpod: calendar day view, customers, services, jobs, sync banner and conflict list, working fully offline.
- Demo seed, Docker image and Compose file, GitHub Actions CI (backend, Docker, Dart core against a live backend, Flutter), MIT licence.

[Unreleased]: https://github.com/mr-mohamad-mr/fieldbook-mobile/compare/v1.1.0...HEAD
[1.1.0]: https://github.com/mr-mohamad-mr/fieldbook-mobile/compare/v1.0.0...v1.1.0
[1.0.0]: https://github.com/mr-mohamad-mr/fieldbook-mobile/releases/tag/v1.0.0
