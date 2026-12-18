from functools import lru_cache

from fastapi import APIRouter, Depends, HTTPException, Request, status
from sqlalchemy import select
from sqlalchemy.orm import Session

from ..config import get_settings
from ..database import get_db
from ..deps import current_user
from ..models import Business, User
from ..schemas import LoginIn, MeOut, RegisterIn, TokenOut
from ..ratelimit import FailureLimiter
from ..security import DUMMY_PASSWORD_HASH, create_access_token, hash_password, verify_password

router = APIRouter(prefix="/auth", tags=["auth"])


@router.post("/register", response_model=TokenOut, status_code=201)
def register(body: RegisterIn, db: Session = Depends(get_db)):
    email = body.email.lower()
    if db.scalar(select(User).where(User.email == email)):
        raise HTTPException(status.HTTP_409_CONFLICT, "Email already registered")
    biz = Business(name=body.business_name, timezone=body.timezone)
    user = User(business=biz, email=email, full_name=body.full_name, password_hash=hash_password(body.password))
    db.add_all([biz, user])
    db.commit()
    return TokenOut(access_token=create_access_token(user.id, biz.id))


@lru_cache
def login_limiters() -> tuple[FailureLimiter, FailureLimiter]:
    """(per-account, per-IP) failure limiters, built once from settings."""
    s = get_settings()
    return (
        FailureLimiter(s.login_max_failures_per_account, s.login_window_seconds),
        FailureLimiter(s.login_max_failures_per_ip, s.login_window_seconds),
    )


def _client_ip(request: Request) -> str:
    # The direct peer. X-Forwarded-For is deliberately not trusted: any client can set it.
    return request.client.host if request.client else "unknown"


@router.post(
    "/login",
    response_model=TokenOut,
    responses={429: {"description": "Too many failed attempts; see the Retry-After header"}},
)
def login(body: LoginIn, request: Request, db: Session = Depends(get_db)):
    email = body.email.lower()
    throttle = get_settings().login_throttle_enabled
    acct_key, ip_key = f"acct:{email}", f"ip:{_client_ip(request)}"
    by_account, by_ip = login_limiters()
    if throttle:
        wait = max(by_account.retry_after(acct_key), by_ip.retry_after(ip_key))
        if wait:
            raise HTTPException(
                status.HTTP_429_TOO_MANY_REQUESTS,
                "Too many failed sign-in attempts. Try again later.",
                headers={"Retry-After": str(wait)},
            )

    user = db.scalar(select(User).where(User.email == email))
    active = user is not None and user.deleted_at is None
    # Always run bcrypt, even for unknown emails, so timing does not reveal accounts.
    password_ok = verify_password(body.password, user.password_hash if active else DUMMY_PASSWORD_HASH)
    if not (active and password_ok):
        if throttle:
            by_account.record_failure(acct_key)
            by_ip.record_failure(ip_key)
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Incorrect email or password")
    if throttle:
        by_account.reset(acct_key)
    return TokenOut(access_token=create_access_token(user.id, user.business_id))


@router.get("/me", response_model=MeOut)
def me(user: User = Depends(current_user)):
    return user
