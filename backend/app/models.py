import uuid
from datetime import datetime, timezone

from collections import defaultdict

from sqlalchemy import JSON, BigInteger, DateTime as _DateTime, ForeignKey, Index, Integer, String, Text, event, select
from sqlalchemy.orm import Session
from sqlalchemy.types import TypeDecorator
from sqlalchemy.orm import Mapped, mapped_column, relationship

from .database import Base
from .state_machine import JobStatus


class DateTime(TypeDecorator):
    """Timezone-aware UTC datetimes, also on SQLite (which drops tzinfo)."""

    impl = _DateTime(timezone=True)
    cache_ok = True

    def process_bind_param(self, value, dialect):
        if value is not None and value.tzinfo is not None:
            value = value.astimezone(timezone.utc)
        return value

    def process_result_value(self, value, dialect):
        if value is not None and value.tzinfo is None:
            value = value.replace(tzinfo=timezone.utc)
        return value


def utcnow() -> datetime:
    return datetime.now(timezone.utc)


def new_id() -> str:
    return str(uuid.uuid4())



class TimestampMixin:
    """Columns the offline-sync engine (stage 2) builds on: version, updated_at, soft delete."""

    created_at: Mapped[datetime] = mapped_column(DateTime(), default=utcnow)
    updated_at: Mapped[datetime] = mapped_column(DateTime(), default=utcnow, onupdate=utcnow, index=True)
    deleted_at: Mapped[datetime | None] = mapped_column(DateTime(), nullable=True)
    version: Mapped[int] = mapped_column(Integer, default=1)


class SyncMixin:
    """`seq` is a per-business, gap-free change counter stamped on every write (see `_assign_seq`).

    The sync changes feed pages on it, so clients resume from an integer cursor instead of
    relying on timestamps (which can tie or arrive out of order).

    `seq` only means something within one business, so each table indexes it as
    (business_id, seq): the feed's `WHERE business_id = ? AND seq > ? ORDER BY seq LIMIT n`
    is then a single index range scan with no sort (see migration 0003).
    """

    seq: Mapped[int] = mapped_column(BigInteger, default=0, server_default="0")


class SyncCounter(Base):
    __tablename__ = "sync_counters"

    business_id: Mapped[str] = mapped_column(ForeignKey("businesses.id"), primary_key=True)
    value: Mapped[int] = mapped_column(BigInteger, default=0)


class Business(Base, TimestampMixin):
    __tablename__ = "businesses"

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=new_id)
    name: Mapped[str] = mapped_column(String(200))
    timezone: Mapped[str] = mapped_column(String(64), default="UTC")

    users: Mapped[list["User"]] = relationship(back_populates="business")


class User(Base, TimestampMixin):
    __tablename__ = "users"

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=new_id)
    business_id: Mapped[str] = mapped_column(ForeignKey("businesses.id"), index=True)
    email: Mapped[str] = mapped_column(String(320), unique=True, index=True)
    full_name: Mapped[str] = mapped_column(String(200))
    password_hash: Mapped[str] = mapped_column(String(255))

    business: Mapped[Business] = relationship(back_populates="users")


class Customer(Base, TimestampMixin, SyncMixin):
    __tablename__ = "customers"
    __table_args__ = (Index("ix_customers_business_seq", "business_id", "seq"),)

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=new_id)
    business_id: Mapped[str] = mapped_column(ForeignKey("businesses.id"), index=True)
    name: Mapped[str] = mapped_column(String(200), index=True)
    phone: Mapped[str | None] = mapped_column(String(50), nullable=True)
    email: Mapped[str | None] = mapped_column(String(320), nullable=True)
    address: Mapped[str | None] = mapped_column(String(500), nullable=True)
    notes: Mapped[str | None] = mapped_column(Text, nullable=True)


class Service(Base, TimestampMixin, SyncMixin):
    __tablename__ = "services"
    __table_args__ = (Index("ix_services_business_seq", "business_id", "seq"),)

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=new_id)
    business_id: Mapped[str] = mapped_column(ForeignKey("businesses.id"), index=True)
    name: Mapped[str] = mapped_column(String(200))
    description: Mapped[str | None] = mapped_column(Text, nullable=True)
    duration_minutes: Mapped[int] = mapped_column(Integer)
    price_cents: Mapped[int] = mapped_column(Integer, default=0)


class Job(Base, TimestampMixin, SyncMixin):
    __tablename__ = "jobs"
    __table_args__ = (
        Index("ix_jobs_business_start", "business_id", "starts_at"),
        Index("ix_jobs_business_seq", "business_id", "seq"),
    )

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=new_id)
    business_id: Mapped[str] = mapped_column(ForeignKey("businesses.id"), index=True)
    customer_id: Mapped[str] = mapped_column(ForeignKey("customers.id"), index=True)
    service_id: Mapped[str] = mapped_column(ForeignKey("services.id"), index=True)
    title: Mapped[str | None] = mapped_column(String(200), nullable=True)
    status: Mapped[str] = mapped_column(String(20), default=JobStatus.scheduled.value, index=True)
    starts_at: Mapped[datetime] = mapped_column(DateTime())
    ends_at: Mapped[datetime] = mapped_column(DateTime())
    location: Mapped[str | None] = mapped_column(String(500), nullable=True)
    notes: Mapped[str | None] = mapped_column(Text, nullable=True)

    customer: Mapped[Customer] = relationship()
    service: Mapped[Service] = relationship()


class IdempotencyRecord(Base):
    """Stored outcome of a sync mutation so a retried push replays instead of re-applying."""

    __tablename__ = "idempotency_records"

    business_id: Mapped[str] = mapped_column(ForeignKey("businesses.id"), primary_key=True)
    key: Mapped[str] = mapped_column(String(128), primary_key=True)
    request_hash: Mapped[str] = mapped_column(String(64))
    result: Mapped[dict] = mapped_column(JSON)
    created_at: Mapped[datetime] = mapped_column(DateTime(), default=utcnow)


class SyncConflict(Base):
    """Audit trail of every conflict the sync engine resolved or refused."""

    __tablename__ = "sync_conflicts"
    __table_args__ = (Index("ix_sync_conflicts_business_created", "business_id", "created_at"),)

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=new_id)
    business_id: Mapped[str] = mapped_column(ForeignKey("businesses.id"), index=True)
    entity: Mapped[str] = mapped_column(String(20))
    entity_id: Mapped[str] = mapped_column(String(36), index=True)
    idempotency_key: Mapped[str] = mapped_column(String(128))
    resolution: Mapped[str] = mapped_column(String(20))  # client_wins | server_wins
    reason: Mapped[str] = mapped_column(String(40))
    fields: Mapped[list] = mapped_column(JSON)
    base_version: Mapped[int | None] = mapped_column(Integer, nullable=True)
    server_version: Mapped[int] = mapped_column(Integer)
    client_updated_at: Mapped[datetime | None] = mapped_column(DateTime(), nullable=True)
    client_data: Mapped[dict] = mapped_column(JSON)
    server_data: Mapped[dict | None] = mapped_column(JSON, nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(), default=utcnow)


@event.listens_for(Session, "before_flush")
def _assign_seq(session: Session, flush_context, instances) -> None:
    """Stamp every new or modified syncable row with the next per-business sequence number.

    The counter row is read FOR UPDATE (a no-op on SQLite, which serialises writers anyway), so on
    PostgreSQL concurrent writers of one business queue up and `seq` is committed in order. A
    reader that has seen seq N can therefore never miss a lower one that commits later.
    """
    targets = [o for o in session.new if isinstance(o, SyncMixin)]
    targets += [o for o in session.dirty if isinstance(o, SyncMixin) and session.is_modified(o)]
    if not targets:
        return
    by_business: dict[str, list] = defaultdict(list)
    for obj in targets:
        by_business[obj.business_id].append(obj)
    for business_id, objs in by_business.items():
        counter = session.execute(
            select(SyncCounter).where(SyncCounter.business_id == business_id).with_for_update()
        ).scalar_one_or_none()
        if counter is None:
            counter = SyncCounter(business_id=business_id, value=0)
            session.add(counter)
        for obj in objs:
            counter.value += 1
            obj.seq = counter.value
