import time

import jwt

from app.config import get_settings


def test_register_login_me(client):
    r = client.post(
        "/auth/register",
        json={"business_name": "Acme", "email": "Owner@Acme.example.com", "full_name": "O", "password": "longenough1"},
    )
    assert r.status_code == 201
    assert r.json()["token_type"] == "bearer"
    r = client.post("/auth/login", json={"email": "owner@acme.example.com", "password": "longenough1"})
    assert r.status_code == 200
    me = client.get("/auth/me", headers={"Authorization": f"Bearer {r.json()['access_token']}"}).json()
    assert me["email"] == "owner@acme.example.com"
    assert me["business"]["name"] == "Acme"
    assert "password_hash" not in me


def test_duplicate_email_conflict(client):
    body = {"business_name": "A", "email": "a@a.example.com", "full_name": "A", "password": "longenough1"}
    assert client.post("/auth/register", json=body).status_code == 201
    assert client.post("/auth/register", json={**body, "email": "A@A.EXAMPLE.COM"}).status_code == 409


def test_register_validation(client):
    base = {"business_name": "A", "email": "a@a.example.com", "full_name": "A", "password": "longenough1"}
    assert client.post("/auth/register", json={**base, "password": "short"}).status_code == 422
    assert client.post("/auth/register", json={**base, "email": "nope"}).status_code == 422
    assert client.post("/auth/register", json={**base, "business_name": ""}).status_code == 422


def test_login_wrong_password_and_unknown_user(client, auth):
    assert client.post("/auth/login", json={"email": "owner@acme.example.com", "password": "badbadbad"}).status_code == 401
    assert client.post("/auth/login", json={"email": "ghost@acme.example.com", "password": "badbadbad"}).status_code == 401


def test_protected_routes_need_token(client):
    for path in ("/auth/me", "/customers", "/services", "/jobs"):
        r = client.get(path)
        assert r.status_code == 401, path
        assert r.headers["www-authenticate"] == "Bearer"


def test_garbage_and_expired_tokens(client):
    assert client.get("/customers", headers={"Authorization": "Bearer abc.def.ghi"}).status_code == 401
    s = get_settings()
    expired = jwt.encode({"sub": "x", "iat": int(time.time()) - 70, "exp": int(time.time()) - 10}, s.secret_key, algorithm=s.jwt_algorithm)
    assert client.get("/customers", headers={"Authorization": f"Bearer {expired}"}).status_code == 401


def test_token_for_missing_user(client):
    s = get_settings()
    tok = jwt.encode({"sub": "nobody", "iat": int(time.time()), "exp": int(time.time()) + 60}, s.secret_key, algorithm=s.jwt_algorithm)
    assert client.get("/auth/me", headers={"Authorization": f"Bearer {tok}"}).status_code == 401


def test_health(client):
    assert client.get("/health").json() == {"status": "ok"}
