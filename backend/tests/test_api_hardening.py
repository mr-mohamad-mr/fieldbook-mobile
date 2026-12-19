"""OWASP API Security Top 10 hardening: input bounds (API4), misconfiguration (API8), inventory (API9)."""
import os
import subprocess
import sys
import uuid
from pathlib import Path

import pytest

from conftest import mut, push1

BACKEND = Path(__file__).resolve().parent.parent


def reg(client, **over):
    body = {"business_name": "B", "email": f"{uuid.uuid4().hex[:8]}@example.com", "full_name": "F", "password": "s3cretpass"}
    body.update(over)
    return client.post("/auth/register", json=body)


# ---- registration input that used to crash or store bad data
def test_password_over_72_bytes_is_a_422_not_a_500(client):
    r = reg(client, password="p" * 80)
    assert r.status_code == 422
    assert "72 bytes" in r.text


def test_password_byte_limit_counts_utf8_bytes_not_characters(client):
    # 40 characters, 80 bytes: under max_length but over what bcrypt accepts.
    assert reg(client, password="é" * 40).status_code == 422
    assert reg(client, password="é" * 36).status_code == 201  # exactly 72 bytes


def test_password_at_72_bytes_can_sign_in(client):
    email = "edge@example.com"
    assert reg(client, email=email, password="x" * 72).status_code == 201
    assert client.post("/auth/login", json={"email": email, "password": "x" * 72}).status_code == 200


@pytest.mark.parametrize("zone", ["Mars/Olympus", "", "../../etc/passwd", "UTC+3"])
def test_unknown_time_zone_is_rejected(client, zone):
    r = reg(client, timezone=zone)
    assert r.status_code == 422, r.text


@pytest.mark.parametrize("zone", ["UTC", "Europe/London", "America/New_York"])
def test_iana_time_zones_are_accepted(client, zone):
    assert reg(client, timezone=zone).status_code == 201


def test_login_password_is_bounded(client):
    r = client.post("/auth/login", json={"email": "a@example.com", "password": "p" * 129})
    assert r.status_code == 422


# ---- free-text and numeric bounds, REST and sync alike
def test_customer_notes_are_capped(client, auth):
    assert client.post("/customers", json={"name": "N", "notes": "n" * 5000}, headers=auth).status_code == 201
    assert client.post("/customers", json={"name": "N", "notes": "n" * 5001}, headers=auth).status_code == 422


def test_service_description_and_price_are_capped(client, auth):
    ok = {"name": "S", "duration_minutes": 30, "price_cents": 2_147_483_647}
    assert client.post("/services", json=ok, headers=auth).status_code == 201
    assert client.post("/services", json={**ok, "price_cents": 2_147_483_648}, headers=auth).status_code == 422
    assert client.post("/services", json={**ok, "description": "d" * 5001}, headers=auth).status_code == 422


def test_job_reference_ids_are_bounded(client, auth):
    body = {"customer_id": "c" * 37, "service_id": "s", "starts_at": "2030-01-01T09:00:00Z"}
    assert client.post("/jobs", json=body, headers=auth).status_code == 422


def test_sync_push_applies_the_same_bounds(client, auth):
    res = push1(client, auth, mut("customer", "create", str(uuid.uuid4()), data={"name": "N", "notes": "n" * 5001}))
    assert res["status"] == "rejected"
    assert res["error"]["code"] == "validation_error" and "notes" in res["error"]["message"]


def test_oversized_body_is_refused_with_413(client, auth):
    big = {"name": "N", "notes": "n" * (2 * 1024 * 1024 + 1)}
    assert client.post("/customers", json=big, headers=auth).status_code == 413


# ---- response headers
@pytest.mark.parametrize("path", ["/health", "/auth/me", "/customers"])
def test_security_headers_on_api_responses(client, auth, path):
    h = client.get(path, headers=auth).headers
    assert h["x-content-type-options"] == "nosniff"
    assert h["x-frame-options"] == "DENY"
    assert h["referrer-policy"] == "no-referrer"
    assert h["cache-control"] == "no-store"
    assert h["content-security-policy"] == "default-src 'none'; frame-ancestors 'none'"


def test_headers_also_on_errors(client):
    h = client.get("/customers").headers  # 401, no token
    assert h["x-content-type-options"] == "nosniff" and "content-security-policy" in h


def test_docs_pages_keep_working_without_the_strict_csp(client):
    r = client.get("/docs")
    assert r.status_code == 200
    assert "content-security-policy" not in r.headers
    assert r.headers["x-frame-options"] == "DENY"


# ---- API inventory
def test_openapi_describes_version_tags_and_licence(client):
    spec = client.get("/openapi.json").json()
    assert spec["info"]["version"] == "1.1.0"
    assert spec["info"]["license"]["name"] == "MIT"
    tags = {t["name"] for t in spec["tags"]}
    assert {"auth", "customers", "services", "jobs", "calendar", "sync", "meta"} <= tags
    used = {t for path in spec["paths"].values() for op in path.values() for t in op.get("tags", [])}
    assert used <= tags, "every route's tag is documented"


def test_docs_can_be_turned_off():
    code = (
        "from fastapi.testclient import TestClient; from app.main import app; c = TestClient(app);"
        "print(c.get('/docs').status_code, c.get('/openapi.json').status_code, c.get('/health').status_code)"
    )
    env = {**os.environ, "FIELDBOOK_DOCS_ENABLED": "false", "FIELDBOOK_DATABASE_URL": "sqlite://"}
    out = subprocess.run([sys.executable, "-c", code], cwd=BACKEND, env=env, capture_output=True, text=True, timeout=60)
    assert out.stdout.split() == ["404", "404", "200"], out.stderr
