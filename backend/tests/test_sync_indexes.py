"""The change feed query is served by a (business_id, seq) index: one range scan, no sort."""
import sqlite3

import pytest
from sqlalchemy import select, text

from app.database import Base, make_engine
from app.models import Customer, Job, Service
from test_migrations import alembic

SYNCED = [Customer, Service, Job]


@pytest.fixture()
def engine():
    e = make_engine("sqlite://")
    Base.metadata.create_all(e)
    yield e
    e.dispose()


def plan(engine, stmt) -> list[str]:
    sql = str(stmt.compile(engine, compile_kwargs={"literal_binds": True}))
    with engine.connect() as c:
        return [row[-1] for row in c.execute(text("EXPLAIN QUERY PLAN " + sql))]


@pytest.mark.parametrize("model", SYNCED, ids=lambda m: m.__tablename__)
def test_feed_query_is_an_index_range_scan_in_seq_order(engine, model):
    stmt = select(model).where(model.business_id == "b1", model.seq > 10).order_by(model.seq).limit(201)
    steps = plan(engine, stmt)
    assert any(f"ix_{model.__tablename__}_business_seq (business_id=? AND seq>?)" in s for s in steps), steps
    assert not any("TEMP B-TREE" in s for s in steps), f"feed needs no sort: {steps}"


@pytest.mark.parametrize("model", SYNCED, ids=lambda m: m.__tablename__)
def test_no_standalone_seq_index(model):
    names = {ix.name for ix in model.__table__.indexes}
    assert f"ix_{model.__tablename__}_business_seq" in names
    assert f"ix_{model.__tablename__}_seq" not in names


def _indexes(db_path, table):
    con = sqlite3.connect(db_path)
    try:
        return {r[1]: [c[2] for c in con.execute(f"pragma index_info('{r[1]}')")] for r in con.execute(f"pragma index_list('{table}')")}
    finally:
        con.close()


def test_migration_0003_swaps_the_indexes_and_back(tmp_path):
    db = tmp_path / "ix.db"
    assert alembic(db, "upgrade", "head").returncode == 0
    for t in ("customers", "services", "jobs"):
        ix = _indexes(db, t)
        assert ix[f"ix_{t}_business_seq"] == ["business_id", "seq"]
        assert f"ix_{t}_seq" not in ix
    down = alembic(db, "downgrade", "0002")
    assert down.returncode == 0, down.stderr
    for t in ("customers", "services", "jobs"):
        ix = _indexes(db, t)
        assert ix[f"ix_{t}_seq"] == ["seq"] and f"ix_{t}_business_seq" not in ix
