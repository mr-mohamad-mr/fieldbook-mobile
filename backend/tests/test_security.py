import time

import jwt
import pytest

from app.config import get_settings
from app.security import create_access_token, decode_token, hash_password, verify_password


def test_password_roundtrip():
    h = hash_password("hunter2hunter2")
    assert h != "hunter2hunter2"
    assert verify_password("hunter2hunter2", h)
    assert not verify_password("wrong", h)


def test_verify_garbage_hash_is_false():
    assert not verify_password("x", "not-a-bcrypt-hash")


def test_token_roundtrip():
    payload = decode_token(create_access_token("u1", "b1"))
    assert payload["sub"] == "u1" and payload["biz"] == "b1"


def test_tampered_token_rejected():
    tok = create_access_token("u1", "b1")
    with pytest.raises(jwt.PyJWTError):
        decode_token(tok[:-2] + ("AA" if not tok.endswith("AA") else "BB"))


def test_expired_token_rejected():
    s = get_settings()
    tok = jwt.encode({"sub": "u", "iat": int(time.time()) - 65, "exp": int(time.time()) - 5}, s.secret_key, algorithm=s.jwt_algorithm)
    with pytest.raises(jwt.ExpiredSignatureError):
        decode_token(tok)


def test_wrong_algorithm_rejected():
    tok = jwt.encode({"sub": "u"}, "k" * 40, algorithm="HS512")
    with pytest.raises(jwt.PyJWTError):
        decode_token(tok)
