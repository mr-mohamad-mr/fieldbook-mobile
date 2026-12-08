import os
import sqlite3
import subprocess
import sys
from pathlib import Path

import pytest

BACKEND = Path(__file__).resolve().parent.parent


def alembic(db_path, *args):
    env = {**os.environ, "FIELDBOOK_DATABASE_URL": f"sqlite:///{db_path}"}
    return subprocess.run(
        [sys.executable, "-m", "alembic", *args], cwd=BACKEND, env=env, capture_output=True, text=True, timeout=60
    )


@pytest.fixture()
def db_path(tmp_path):
    return tmp_path / "mig.db"


def test_upgrade_head_and_no_model_drift(db_path):
    assert alembic(db_path, "upgrade", "head").returncode == 0
    check = alembic(db_path, "check")
    assert check.returncode == 0, check.stdout + check.stderr
    tables = {r[0] for r in sqlite3.connect(db_path).execute("select name from sqlite_master where type='table'")}
    assert {"sync_counters", "idempotency_records", "sync_conflicts"} <= tables


def test_downgrade_to_0001_removes_sync_objects(db_path):
    assert alembic(db_path, "upgrade", "head").returncode == 0
    assert alembic(db_path, "downgrade", "0001").returncode == 0
    tables = {r[0] for r in sqlite3.connect(db_path).execute("select name from sqlite_master where type='table'")}
    assert "sync_counters" not in tables and "customers" in tables


def test_backfill_numbers_existing_rows_per_business(db_path):
    assert alembic(db_path, "upgrade", "0001").returncode == 0
    con = sqlite3.connect(db_path)
    ts = "2026-01-01 00:00:00.000000"
    for biz in ("b1", "b2"):
        con.execute("insert into businesses(id,name,timezone,created_at,updated_at,version) values (?,?,?,?,?,1)", (biz, biz, "UTC", ts, ts))
    rows = [("c1", "b1", "2026-01-01 00:00:01"), ("c2", "b1", "2026-01-01 00:00:02"), ("c3", "b2", "2026-01-01 00:00:03")]
    for cid, biz, upd in rows:
        con.execute(
            "insert into customers(id,business_id,name,created_at,updated_at,version) values (?,?,?,?,?,1)", (cid, biz, cid, ts, upd)
        )
    con.execute("insert into services(id,business_id,name,duration_minutes,price_cents,created_at,updated_at,version) values ('s1','b1','s',30,0,?,?,1)", (ts, "2026-01-01 00:00:00"))
    con.commit()
    con.close()
    assert alembic(db_path, "upgrade", "head").returncode == 0
    con = sqlite3.connect(db_path)
    assert dict(con.execute("select id, seq from customers")) == {"c1": 2, "c2": 3, "c3": 1}
    assert dict(con.execute("select id, seq from services")) == {"s1": 1}
    assert dict(con.execute("select business_id, value from sync_counters")) == {"b1": 3, "b2": 1}
