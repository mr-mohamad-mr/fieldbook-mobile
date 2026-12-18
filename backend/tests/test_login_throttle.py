"""Failed-login throttling, user-enumeration timing and required JWT claims."""

import time

import jwt
import pytest

from app import security
from app.config import get_settings
from app.ratelimit import FailureLimiter
from app.routers import auth as auth_router
from app.security import create_access_token, decode_token

from conftest import register

EMAIL = "owner@acme.example.com"
GOOD = "s3cretpass"


def login(client, email=EMAIL, password=GOOD):
    return client.post("/auth/login", json={"email": email, "password": password})


class FakeClock:
    def __init__(self, t=1000.0):
        self.t = t

    def __call__(self):
        return self.t


# ---- FailureLimiter unit behaviour


def test_limiter_blocks_after_max_failures_and_reports_wait():
    clock = FakeClock()
    lim = FailureLimiter(3, 60, clock=clock)
    for _ in range(2):
        lim.record_failure("k")
        assert lim.retry_after("k") == 0
    lim.record_failure("k")
    assert lim.retry_after("k") == 60
    clock.t += 59.2
    assert lim.retry_after("k") == 1  # rounds up, never 0 while still blocked
    clock.t += 0.8
    assert lim.retry_after("k") == 0


def test_limiter_window_slides_one_failure_at_a_time():
    clock = FakeClock()
    lim = FailureLimiter(2, 100, clock=clock)
    lim.record_failure("k")  # t=1000
    clock.t = 1050
    lim.record_failure("k")  # t=1050, now blocked until the first expires
    assert lim.retry_after("k") == 50
    clock.t = 1100  # first failure expires; one left in window
    assert lim.retry_after("k") == 0
    lim.record_failure("k")  # t=1100: blocked until 1050's failure expires
    assert lim.retry_after("k") == 50


def test_limiter_keys_are_independent_and_reset_clears():
    lim = FailureLimiter(1, 60, clock=FakeClock())
    lim.record_failure("a")
    assert lim.retry_after("a") > 0
    assert lim.retry_after("b") == 0
    lim.reset("a")
    assert lim.retry_after("a") == 0


def test_limiter_memory_is_bounded():
    clock = FakeClock()
    lim = FailureLimiter(5, 10, clock=clock)
    for i in range(50):
        lim.record_failure(f"old{i}")
    for _ in range(20):
        lim.record_failure("hot")
    assert len(lim._failures["hot"]) == 5  # history capped at the limit
    clock.t += 11
    lim.MAX_KEYS = 10
    lim.record_failure("new")  # over MAX_KEYS: expired keys are swept
    assert lim.tracked_keys() == 1


@pytest.mark.parametrize("bad", [(0, 60), (3, 0), (3, -1)])
def test_limiter_rejects_nonsense_settings(bad):
    with pytest.raises(ValueError):
        FailureLimiter(*bad)


# ---- /auth/login throttling end to end


def test_account_locks_after_five_failures_even_for_right_password(client, auth):
    for _ in range(5):
        assert login(client, password="wrong-pass").status_code == 401
    r = login(client)  # correct password, but the account is throttled
    assert r.status_code == 429
    assert int(r.headers["retry-after"]) > 0
    assert "Too many" in r.json()["detail"]


def test_successful_login_clears_account_failures(client, auth):
    for _ in range(4):
        assert login(client, password="wrong-pass").status_code == 401
    assert login(client).status_code == 200
    # Counter was reset, so four more misses still do not lock the account.
    for _ in range(4):
        assert login(client, password="wrong-pass").status_code == 401
    assert login(client).status_code == 200


def test_lock_is_per_account(client, auth):
    register(client, email="second@acme.example.com", biz="Second")
    for _ in range(5):
        login(client, password="wrong-pass")
    assert login(client).status_code == 429
    assert login(client, email="second@acme.example.com").status_code == 200


def test_email_case_does_not_bypass_the_lock(client, auth):
    for i in range(5):
        email = EMAIL.upper() if i % 2 else EMAIL
        assert login(client, email=email, password="wrong-pass").status_code == 401
    assert login(client, email="Owner@ACME.example.com").status_code == 429


def test_spraying_many_accounts_from_one_ip_is_throttled(client):
    ip_limit = get_settings().login_max_failures_per_ip
    for i in range(ip_limit):
        r = login(client, email=f"guess{i}@acme.example.com", password="wrong-pass")
        assert r.status_code == 401, i
    r = login(client, email="fresh@acme.example.com", password="wrong-pass")
    assert r.status_code == 429


def test_lock_expires_after_the_window(client, auth, monkeypatch):
    clock = FakeClock()
    by_account, by_ip = auth_router.login_limiters()
    monkeypatch.setattr(by_account, "_clock", clock)
    monkeypatch.setattr(by_ip, "_clock", clock)
    for _ in range(5):
        login(client, password="wrong-pass")
    assert login(client).status_code == 429
    clock.t += get_settings().login_window_seconds
    assert login(client).status_code == 200


def test_throttle_can_be_disabled(client, auth, monkeypatch):
    monkeypatch.setattr(get_settings(), "login_throttle_enabled", False)
    for _ in range(8):
        assert login(client, password="wrong-pass").status_code == 401
    assert login(client).status_code == 200


def test_throttled_requests_skip_password_hashing(client, auth, monkeypatch):
    for _ in range(5):
        login(client, password="wrong-pass")
    calls = []
    monkeypatch.setattr(auth_router, "verify_password", lambda *a: calls.append(a) or True)
    assert login(client).status_code == 429
    assert calls == []  # a locked-out guesser cannot burn server CPU on bcrypt


def test_429_is_documented_in_openapi(client):
    spec = client.get("/openapi.json").json()
    assert "429" in spec["paths"]["/auth/login"]["post"]["responses"]


# ---- timing: unknown emails still pay for bcrypt


def test_unknown_email_still_runs_bcrypt_against_dummy_hash(client, monkeypatch):
    seen = []
    real = auth_router.verify_password

    def spy(password, hashed):
        seen.append(hashed)
        return real(password, hashed)

    monkeypatch.setattr(auth_router, "verify_password", spy)
    assert login(client, email="ghost@acme.example.com").status_code == 401
    assert seen == [security.DUMMY_PASSWORD_HASH]


def test_deleted_user_cannot_log_in_and_pays_dummy_hash(client, auth, db_session, monkeypatch):
    from datetime import datetime, timezone

    from sqlalchemy import select

    from app.models import User

    user = db_session.scalar(select(User).where(User.email == EMAIL))
    user.deleted_at = datetime.now(timezone.utc)
    db_session.commit()
    seen = []
    monkeypatch.setattr(auth_router, "verify_password", lambda p, h: seen.append(h) or True)
    assert login(client).status_code == 401
    assert seen == [security.DUMMY_PASSWORD_HASH]


def test_dummy_hash_is_a_real_bcrypt_hash():
    assert security.DUMMY_PASSWORD_HASH.startswith("$2")
    assert not security.verify_password("anything", security.DUMMY_PASSWORD_HASH)


# ---- required JWT claims


@pytest.mark.parametrize("missing", ["exp", "iat", "sub"])
def test_tokens_missing_a_required_claim_are_rejected(missing):
    s = get_settings()
    now = int(time.time())
    claims = {"sub": "u1", "biz": "b1", "iat": now, "exp": now + 60}
    claims.pop(missing)
    tok = jwt.encode(claims, s.secret_key, algorithm=s.jwt_algorithm)
    with pytest.raises(jwt.MissingRequiredClaimError):
        decode_token(tok)


def test_never_expiring_token_is_refused_by_the_api(client, auth):
    s = get_settings()
    me = client.get("/auth/me", headers=auth).json()
    forever = jwt.encode({"sub": me["id"], "iat": int(time.time())}, s.secret_key, algorithm=s.jwt_algorithm)
    r = client.get("/auth/me", headers={"Authorization": f"Bearer {forever}"})
    assert r.status_code == 401


def test_issued_tokens_carry_the_required_claims():
    payload = decode_token(create_access_token("u1", "b1"))
    assert {"sub", "iat", "exp", "biz"} <= payload.keys()
