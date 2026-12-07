import pytest
from fastapi.testclient import TestClient
from sqlalchemy.orm import sessionmaker

from app.database import Base, get_db, make_engine
from app.main import app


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
