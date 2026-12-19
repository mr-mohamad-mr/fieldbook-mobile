from datetime import datetime
from typing import Generic, TypeVar
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

from pydantic import BaseModel, ConfigDict, EmailStr, Field, field_validator, model_validator

from .state_machine import JobStatus

T = TypeVar("T")

# Input bounds (OWASP API4, unrestricted resource consumption): every free-text field
# has a ceiling, and integers stay inside a 32-bit SQL INTEGER column.
NOTES_MAX = 5000
INT32_MAX = 2_147_483_647
# bcrypt only reads the first 72 bytes of a password and the bcrypt package refuses
# longer input, so registration rejects it up front instead of failing with a 500.
BCRYPT_MAX_BYTES = 72


class ORM(BaseModel):
    model_config = ConfigDict(from_attributes=True)


class Page(BaseModel, Generic[T]):
    items: list[T]
    total: int
    page: int
    page_size: int
    pages: int


# ---- auth
class RegisterIn(BaseModel):
    business_name: str = Field(min_length=1, max_length=200)
    timezone: str = Field(default="UTC", max_length=64, description="IANA time zone, e.g. Europe/London")
    email: EmailStr
    full_name: str = Field(min_length=1, max_length=200)
    password: str = Field(min_length=8, max_length=128)

    @field_validator("timezone")
    @classmethod
    def _known_zone(cls, v: str) -> str:
        try:
            ZoneInfo(v)
        except (ZoneInfoNotFoundError, ValueError):
            raise ValueError("unknown time zone; use an IANA name such as Europe/London") from None
        return v

    @field_validator("password")
    @classmethod
    def _bcrypt_length(cls, v: str) -> str:
        if len(v.encode()) > BCRYPT_MAX_BYTES:
            raise ValueError(f"password must be at most {BCRYPT_MAX_BYTES} bytes")
        return v


class LoginIn(BaseModel):
    email: EmailStr
    password: str = Field(min_length=1, max_length=128)


class TokenOut(BaseModel):
    access_token: str
    token_type: str = "bearer"


class BusinessOut(ORM):
    id: str
    name: str
    timezone: str


class UserOut(ORM):
    id: str
    email: str
    full_name: str
    business_id: str


class MeOut(UserOut):
    business: BusinessOut


# ---- customers
class CustomerIn(BaseModel):
    name: str = Field(min_length=1, max_length=200)
    phone: str | None = Field(default=None, max_length=50)
    email: EmailStr | None = None
    address: str | None = Field(default=None, max_length=500)
    notes: str | None = Field(default=None, max_length=NOTES_MAX)


class CustomerPatch(BaseModel):
    name: str | None = Field(default=None, min_length=1, max_length=200)
    phone: str | None = Field(default=None, max_length=50)
    email: EmailStr | None = None
    address: str | None = Field(default=None, max_length=500)
    notes: str | None = Field(default=None, max_length=NOTES_MAX)


class CustomerOut(ORM):
    id: str
    name: str
    phone: str | None
    email: str | None
    address: str | None
    notes: str | None
    version: int
    created_at: datetime
    updated_at: datetime


# ---- services
class ServiceIn(BaseModel):
    name: str = Field(min_length=1, max_length=200)
    description: str | None = Field(default=None, max_length=NOTES_MAX)
    duration_minutes: int = Field(gt=0, le=24 * 60)
    price_cents: int = Field(default=0, ge=0, le=INT32_MAX)


class ServicePatch(BaseModel):
    name: str | None = Field(default=None, min_length=1, max_length=200)
    description: str | None = Field(default=None, max_length=NOTES_MAX)
    duration_minutes: int | None = Field(default=None, gt=0, le=24 * 60)
    price_cents: int | None = Field(default=None, ge=0, le=INT32_MAX)


class ServiceOut(ORM):
    id: str
    name: str
    description: str | None
    duration_minutes: int
    price_cents: int
    version: int
    created_at: datetime
    updated_at: datetime


# ---- jobs
def _aware(v: datetime) -> datetime:
    if v.tzinfo is None:
        raise ValueError("datetime must include a timezone offset")
    return v


class JobIn(BaseModel):
    customer_id: str = Field(max_length=36)
    service_id: str = Field(max_length=36)
    title: str | None = Field(default=None, max_length=200)
    starts_at: datetime
    ends_at: datetime | None = None  # defaults to starts_at + service duration
    location: str | None = Field(default=None, max_length=500)
    notes: str | None = Field(default=None, max_length=NOTES_MAX)

    _tz_start = field_validator("starts_at")(_aware)

    @field_validator("ends_at")
    @classmethod
    def _tz_end(cls, v):
        return None if v is None else _aware(v)

    @model_validator(mode="after")
    def _order(self):
        if self.ends_at is not None and self.ends_at <= self.starts_at:
            raise ValueError("ends_at must be after starts_at")
        return self


class JobPatch(BaseModel):
    customer_id: str | None = Field(default=None, max_length=36)
    service_id: str | None = Field(default=None, max_length=36)
    title: str | None = Field(default=None, max_length=200)
    starts_at: datetime | None = None
    ends_at: datetime | None = None
    location: str | None = Field(default=None, max_length=500)
    notes: str | None = Field(default=None, max_length=NOTES_MAX)

    @field_validator("starts_at", "ends_at")
    @classmethod
    def _tz(cls, v):
        return None if v is None else _aware(v)


class StatusChangeIn(BaseModel):
    status: JobStatus


class JobOut(ORM):
    id: str
    customer_id: str
    service_id: str
    title: str | None
    status: JobStatus
    starts_at: datetime
    ends_at: datetime
    location: str | None
    notes: str | None
    version: int
    created_at: datetime
    updated_at: datetime
