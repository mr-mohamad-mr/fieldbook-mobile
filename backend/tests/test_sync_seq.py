from sqlalchemy import select

from app.models import Business, Customer, SyncCounter


def _biz(db, name="B"):
    b = Business(name=name)
    db.add(b)
    db.flush()
    return b


def test_new_rows_get_increasing_seq(db_session):
    b = _biz(db_session)
    rows = [Customer(business_id=b.id, name=f"c{i}") for i in range(3)]
    db_session.add_all(rows)
    db_session.commit()
    assert sorted(r.seq for r in rows) == [1, 2, 3]
    assert db_session.get(SyncCounter, b.id).value == 3


def test_modifying_a_row_gives_it_a_fresh_seq(db_session):
    b = _biz(db_session)
    c = Customer(business_id=b.id, name="a")
    db_session.add(c)
    db_session.commit()
    c.name = "b"
    db_session.commit()
    assert c.seq == 2


def test_untouched_flush_does_not_consume_seq(db_session):
    b = _biz(db_session)
    c = Customer(business_id=b.id, name="a")
    db_session.add(c)
    db_session.commit()
    db_session.commit()
    assert db_session.get(SyncCounter, b.id).value == 1


def test_counters_are_independent_per_business(db_session):
    a, b = _biz(db_session, "A"), _biz(db_session, "B")
    db_session.add_all([Customer(business_id=a.id, name="1"), Customer(business_id=a.id, name="2"), Customer(business_id=b.id, name="3")])
    db_session.commit()
    assert db_session.get(SyncCounter, a.id).value == 2
    assert db_session.get(SyncCounter, b.id).value == 1
    seqs_b = db_session.scalars(select(Customer.seq).where(Customer.business_id == b.id)).all()
    assert seqs_b == [1]


def test_seq_is_shared_across_entity_types_in_a_business(client, auth, customer, service):
    feed = client.get("/sync/changes", headers=auth).json()["changes"]
    assert [r["seq"] for r in feed] == [1, 2]
    assert [r["entity"] for r in feed] == ["customer", "service"]


def test_rest_delete_bumps_seq_and_leaves_tombstone(client, auth, customer):
    client.delete(f"/customers/{customer['id']}", headers=auth)
    feed = client.get("/sync/changes", headers=auth).json()["changes"]
    assert len(feed) == 1 and feed[0]["seq"] == 2 and feed[0]["deleted_at"] is not None and feed[0]["data"] is None
