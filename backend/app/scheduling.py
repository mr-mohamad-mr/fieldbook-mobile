"""Calendar rules: overlap detection, agenda grouping and free-slot search.

Intervals are half-open ([starts_at, ends_at)), so back-to-back jobs never conflict.
Cancelled and soft-deleted jobs do not occupy the calendar.
"""
from datetime import date, datetime, time, timedelta, timezone
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

from sqlalchemy import select
from sqlalchemy.orm import Session

from .models import Job
from .state_machine import JobStatus


def find_overlaps(
    db: Session, business_id: str, starts_at: datetime, ends_at: datetime, exclude_job_id: str | None = None
) -> list[Job]:
    stmt = select(Job).where(
        Job.business_id == business_id,
        Job.deleted_at.is_(None),
        Job.status != JobStatus.cancelled.value,
        Job.starts_at < ends_at,
        Job.ends_at > starts_at,
    )
    if exclude_job_id:
        stmt = stmt.where(Job.id != exclude_job_id)
    return list(db.scalars(stmt.order_by(Job.starts_at, Job.id)))


def normalize_job_patch(job: Job, data: dict) -> dict:
    """Apply the time rules of a job edit and return the final patch.

    Moving only `starts_at` keeps the job's duration. Raises ValueError for an invalid interval.
    """
    data = dict(data)
    starts = data.get("starts_at", job.starts_at)
    ends = data.get("ends_at", job.ends_at)
    if "starts_at" in data and "ends_at" not in data:
        ends = starts + (job.ends_at - job.starts_at)
        data["ends_at"] = ends
    if ends <= starts:
        raise ValueError("ends_at must be after starts_at")
    return data


def zone_for(name: str) -> ZoneInfo:
    try:
        return ZoneInfo(name)
    except (ZoneInfoNotFoundError, ValueError):
        return ZoneInfo("UTC")


def local_day_bounds(day: date, zone: ZoneInfo) -> tuple[datetime, datetime]:
    """Start (inclusive) and end (exclusive) of a local calendar day, as UTC instants."""
    start = datetime.combine(day, time.min, tzinfo=zone).astimezone(timezone.utc)
    end = datetime.combine(day + timedelta(days=1), time.min, tzinfo=zone).astimezone(timezone.utc)
    return start, end


def agenda(db: Session, business_id: str, zone: ZoneInfo, first: date, last: date, include_cancelled: bool) -> list[dict]:
    """Jobs grouped by the local date they start on, every day in [first, last] present."""
    start, _ = local_day_bounds(first, zone)
    _, end = local_day_bounds(last, zone)
    stmt = select(Job).where(
        Job.business_id == business_id, Job.deleted_at.is_(None), Job.starts_at >= start, Job.starts_at < end
    )
    if not include_cancelled:
        stmt = stmt.where(Job.status != JobStatus.cancelled.value)
    days: dict[date, list[Job]] = {first + timedelta(days=i): [] for i in range((last - first).days + 1)}
    for job in db.scalars(stmt.order_by(Job.starts_at, Job.id)):
        days[job.starts_at.astimezone(zone).date()].append(job)
    return [{"date": d, "jobs": jobs} for d, jobs in days.items()]


def free_slots(
    db: Session,
    business_id: str,
    zone: ZoneInfo,
    day: date,
    duration: timedelta,
    day_start: time,
    day_end: time,
    step: timedelta,
) -> list[tuple[datetime, datetime]]:
    window_start = datetime.combine(day, day_start, tzinfo=zone).astimezone(timezone.utc)
    window_end = datetime.combine(day, day_end, tzinfo=zone).astimezone(timezone.utc)
    if window_end <= window_start:
        return []
    busy = find_overlaps(db, business_id, window_start, window_end)
    slots = []
    cursor = window_start
    while cursor + duration <= window_end:
        end = cursor + duration
        if not any(j.starts_at < end and j.ends_at > cursor for j in busy):
            slots.append((cursor.astimezone(zone), end.astimezone(zone)))
        cursor += step
    return slots
