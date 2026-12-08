from datetime import date, datetime, time
from typing import Literal

from pydantic import BaseModel, Field, field_validator, model_validator

from .schemas import JobOut

Entity = Literal["customer", "service", "job"]
Op = Literal["create", "update", "delete", "status"]


class SyncRecord(BaseModel):
    """One row of the changes feed. A tombstone has `deleted_at` set and `data` null."""

    entity: Entity
    id: str
    seq: int
    version: int
    updated_at: datetime
    deleted_at: datetime | None
    data: dict | None


class ChangesOut(BaseModel):
    changes: list[SyncRecord]
    cursor: int = Field(description="Pass as `since` on the next pull")
    has_more: bool
    server_time: datetime


class MutationIn(BaseModel):
    idempotency_key: str = Field(min_length=8, max_length=128)
    entity: Entity
    op: Op
    id: str = Field(min_length=36, max_length=36, description="Client-generated UUID")
    base_version: int | None = Field(default=None, ge=1, description="Server version the client edited from")
    client_updated_at: datetime | None = Field(
        default=None, description="When the user made the edit; drives last-write-wins. Defaults to receipt time."
    )
    data: dict = Field(default_factory=dict)

    @field_validator("client_updated_at")
    @classmethod
    def _aware(cls, v):
        if v is not None and v.tzinfo is None:
            raise ValueError("client_updated_at must include a timezone offset")
        return v

    @model_validator(mode="after")
    def _rules(self):
        if self.op in ("update", "delete") and self.base_version is None:
            raise ValueError(f"base_version is required for {self.op}")
        if self.op == "status" and self.entity != "job":
            raise ValueError("status changes only apply to jobs")
        return self


class PushIn(BaseModel):
    mutations: list[MutationIn] = Field(min_length=1, max_length=100)


class ErrorInfo(BaseModel):
    code: str
    message: str


class ConflictInfo(BaseModel):
    resolution: Literal["client_wins", "server_wins"]
    reason: str
    fields: list[str]
    base_version: int | None
    server_version: int


class MutationResult(BaseModel):
    idempotency_key: str
    status: Literal["applied", "conflict", "rejected"]
    applied: bool
    replayed: bool = False
    record: SyncRecord | None = None
    conflict: ConflictInfo | None = None
    error: ErrorInfo | None = None
    overlaps: list[str] = Field(default_factory=list, description="Active jobs this job's slot overlaps")


class PushOut(BaseModel):
    results: list[MutationResult]
    cursor: int


class ConflictOut(BaseModel):
    id: str
    entity: str
    entity_id: str
    idempotency_key: str
    resolution: str
    reason: str
    fields: list
    base_version: int | None
    server_version: int
    client_updated_at: datetime | None
    client_data: dict
    server_data: dict | None
    created_at: datetime

    model_config = {"from_attributes": True}


class ConflictCheckOut(BaseModel):
    has_conflict: bool
    conflicts: list[JobOut]


class AgendaDay(BaseModel):
    date: date
    jobs: list[JobOut]


class AgendaOut(BaseModel):
    timezone: str
    days: list[AgendaDay]


class Slot(BaseModel):
    starts_at: datetime
    ends_at: datetime


class FreeSlotsOut(BaseModel):
    timezone: str
    date: date
    duration_minutes: int
    slots: list[Slot]
