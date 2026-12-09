# mobile/

Flutter app for FieldBook: booking calendar, customers, services and the job status flow, working offline and syncing with the FastAPI backend in `../backend`.

```
mobile/
  packages/fieldbook_core/   pure Dart: SQLite store, outbox, sync engine, HTTP client, calendar maths
  lib/                       Flutter UI + Riverpod state
  test/                      widget, provider and unit tests
```

## How it works

- **Local first.** Every write goes to SQLite and into an outbox in one transaction, so the app is fully usable with no connection. Edits to a row that has not reached the server are folded into its queued create; an offline create followed by a delete never touches the network. Updates only carry the fields that changed.
- **Sync.** `SyncEngine` pushes the outbox in batches of up to 100 (`POST /sync/push`, one idempotency key per change, safe to retry), then pulls `GET /sync/changes` from its stored cursor, applying tombstones for deletes. A cursor the server does not recognise (409 `cursor_ahead`) triggers a wipe and full resync. Rows with unsent edits are not overwritten by a pull.
- **Conflicts.** The server arbitrates (last write wins on the edit time, status changes through the state machine) and reports what it did; the app keeps that log and shows it under the conflicts icon.
- **Job status flow.** `scheduled → en_route → in_progress → completed`, with `cancelled` reachable from any active state; the app offers only legal moves, mirroring the backend.
- **Calendar.** Day view, overlap warning when booking (you can still book anyway), and overlapping jobs flagged in the list. Cancelled jobs free their slot.

## Run

Platform folders are not committed yet. Generate them once, then run:

```bash
cd mobile
flutter create --platforms=android,ios --project-name fieldbook_mobile .
flutter pub get
flutter run
```

The default API address is `http://10.0.2.2:8000` (the Android emulator's alias for your machine). Change it under **Server** on the sign-in screen.

## Test

```bash
# data layer (pure Dart, needs libsqlite3 on the machine)
cd packages/fieldbook_core && dart pub get && dart test

# same client against a live backend
FIELDBOOK_API_URL=http://127.0.0.1:8000 dart test -t integration

# app
cd ../.. && flutter analyze && flutter test
```
