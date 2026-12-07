from datetime import datetime
from typing import Generic, TypeVar

from pydantic import BaseModel, ConfigDict, EmailStr, Field, field_validator, model_validator

from .state_machine import JobStatus

T = TypeVar("T")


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
    timezone: str = "UTC"
    email: EmailStr
    full_name: str = Field(min_length=1, max_length=200)
    password: str = Field(min_length=8, max_length=128)


class LoginIn(BaseModel):
    email: EmailStr
    password: str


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
    notes: str | None = None


class CustomerPatch(BaseModel):
    name: str | None = Field(default=None, min_length=1, max_length=200)
    phone: str | None = Field(default=None, max_length=50)
    email: EmailStr | None = None
    address: str | None = Field(default=None, max_length=500)
    notes: str | None = None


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
    description: str | None = None
    duration_minutes: int = Field(gt=0, le=24 * 60)
    price_cents: int = Field(default=0, ge=0)


class ServicePatch(BaseModel):
    name: str | None = Field(default=None, min_length=1, max_length=200)
    description: str | None = None
    duration_minutes: int | None = Field(default=None, gt=0, le=24 * 60)
    price_cents: int | None = Field(default=None, ge=0)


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
    customer_id: str
    service_id: str
    title: str | None = Field(default=None, max_length=200)
    starts_at: datetime
    ends_at: datetime | None = None  # defaults to starts_at + service duration
    location: str | None = Field(default=None, max_length=500)
    notes: str | None = None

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
    customer_id: str | None = None
    service_id: str | None = None
    title: str | None = Field(default=None, max_length=200)
    starts_at: datetime | None = None
    ends_at: datetime | None = None
    location: str | None = Field(default=None, max_length=500)
    notes: str | None = None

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
