#!/bin/sh
# Apply migrations, optionally load demo data, then start the server.
set -eu

alembic upgrade head

if [ "${FIELDBOOK_SEED_DEMO:-0}" = "1" ]; then
    python -m app.seed
fi

exec "$@"
