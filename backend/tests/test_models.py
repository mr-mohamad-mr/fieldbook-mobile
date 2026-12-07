import time

from sqlalchemy import select

from app.models import Business, Customer


def test_soft_delete_keeps_row_and_bumps_version(client, auth, db_session):
    cid = client.post("/customers", json={"name": "Keep"}, headers=auth).json()["id"]
    client.delete(f"/customers/{cid}", headers=auth)
    row = db_session.scalar(select(Customer).where(Customer.id == cid))
    assert row is not None and row.deleted_at is not None and row.version == 2


def test_datetimes_are_utc_aware(client, auth, db_session):
    cid = client.post("/customers", json={"name": "T"}, headers=auth).json()["id"]
    row = db_session.get(Customer, cid)
    assert row.created_at.tzinfo is not None and row.updated_at.utcoffset().total_seconds() == 0


def test_updated_at_advances_on_patch(client, auth):
    c = client.post("/customers", json={"name": "T"}, headers=auth).json()
    time.sleep(0.01)
    c2 = client.patch(f"/customers/{c['id']}", json={"name": "U"}, headers=auth).json()
    assert c2["updated_at"] > c["updated_at"] and c2["created_at"] == c["created_at"]


def test_register_creates_business_with_timezone(client, auth, db_session):
    biz = db_session.scalars(select(Business)).one()
    assert biz.name == "Acme Plumbing" and biz.timezone == "Asia/Tehran"
