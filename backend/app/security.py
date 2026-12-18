from datetime import datetime, timedelta, timezone

import bcrypt
import jwt

from .config import get_settings


def hash_password(password: str) -> str:
    return bcrypt.hashpw(password.encode(), bcrypt.gensalt()).decode()


# A real bcrypt hash of a random throwaway value. Logins for unknown emails are
# checked against it so they cost the same bcrypt work as a real account and the
# response time does not reveal which emails are registered.
DUMMY_PASSWORD_HASH = bcrypt.hashpw(b"fieldbook-no-such-user", bcrypt.gensalt()).decode()


def verify_password(password: str, hashed: str) -> bool:
    try:
        return bcrypt.checkpw(password.encode(), hashed.encode())
    except ValueError:
        return False


def create_access_token(user_id: str, business_id: str) -> str:
    s = get_settings()
    now = datetime.now(timezone.utc)
    payload = {
        "sub": user_id,
        "biz": business_id,
        "iat": now,
        "exp": now + timedelta(minutes=s.access_token_minutes),
    }
    return jwt.encode(payload, s.secret_key, algorithm=s.jwt_algorithm)


def decode_token(token: str) -> dict:
    s = get_settings()
    # Every token we issue carries these claims; refuse any token that lacks one
    # (a token without "exp" would otherwise never expire).
    return jwt.decode(
        token,
        s.secret_key,
        algorithms=[s.jwt_algorithm],
        options={"require": ["exp", "iat", "sub"]},
    )
