import pytest
from fastapi.testclient import TestClient
from sqlalchemy.orm import sessionmaker

from app.database import Base, get_db, make_engine
from app.main import app


@pytest.fixture(autouse=True)
def _fresh_login_limiters():
    """Failed-login counters live in process memory; start every test clean."""
    from app.routers.auth import login_limiters

    for limiter in login_limiters():
        limiter.reset()
    yield
    for limiter in login_limiters():
        limiter.reset()


@pytest.fixture()
def db_session():
    engine = make_engine("sqlite://")
    Base.metadata.create_all(engine)
    Session = sessionmaker(bind=engine, autoflush=False, expire_on_commit=False)
    session = Session()
    yield session
    session.close()
    engine.dispose()


@pytest.fixture()
def client(db_session):
    def override():
        yield db_session

    app.dependency_overrides[get_db] = override
    with TestClient(app) as c:
        yield c
    app.dependency_overrides.clear()


def register(client, email="owner@acme.example.com", biz="Acme Plumbing", password="s3cretpass"):
    r = client.post(
        "/auth/register",
        json={"business_name": biz, "email": email, "full_name": "Owner", "password": password, "timezone": "Asia/Tehran"},
    )
    assert r.status_code == 201, r.text
    return {"Authorization": f"Bearer {r.json()['access_token']}"}


@pytest.fixture()
def auth(client):
    return register(client)


@pytest.fixture()
def other_auth(client):
    return register(client, email="rival@other.example.com", biz="Other Co")


@pytest.fixture()
def customer(client, auth):
    return client.post("/customers", json={"name": "Dana Rivers", "phone": "555-0101"}, headers=auth).json()


@pytest.fixture()
def service(client, auth):
    return client.post(
        "/services", json={"name": "Boiler check", "duration_minutes": 90, "price_cents": 12000}, headers=auth
    ).json()


# ---- sync helpers
import uuid as _uuid
from datetime import datetime as _dt, timedelta as _td, timezone as _tz

T0 = _dt(2026, 3, 2, 9, 0, tzinfo=_tz.utc)  # a Monday


def iso(dt):
    return dt.isoformat()


def mut(entity, op, id=None, base=None, data=None, key=None, at=None):
    m = {
        "idempotency_key": key or f"k-{_uuid.uuid4()}",
        "entity": entity,
        "op": op,
        "id": id or str(_uuid.uuid4()),
        "data": data or {},
    }
    if base is not None:
        m["base_version"] = base
    if at is not None:
        m["client_updated_at"] = iso(at)
    return m


def push(client, auth, *mutations):
    r = client.post("/sync/push", json={"mutations": list(mutations)}, headers=auth)
    assert r.status_code == 200, r.text
    return r.json()


def push1(client, auth, m):
    return push(client, auth, m)["results"][0]


def pull(client, auth, since=0, limit=200):
    r = client.get("/sync/changes", params={"since": since, "limit": limit}, headers=auth)
    assert r.status_code == 200, r.text
    return r.json()


def make_job(client, auth, customer, service, start=T0, minutes=60, **extra):
    r = client.post(
        "/jobs",
        json={
            "customer_id": customer["id"],
            "service_id": service["id"],
            "starts_at": iso(start),
            "ends_at": iso(start + _td(minutes=minutes)),
            **extra,
        },
        headers=auth,
    )
    assert r.status_code == 201, r.text
    return r.json()
