from datetime import date, datetime, time, timedelta

from fastapi import APIRouter, Depends, HTTPException, Query, status
from sqlalchemy.orm import Session

from ..database import get_db
from ..deps import current_user
from ..models import User
from ..scheduling import agenda, find_overlaps, free_slots, zone_for
from ..sync_schemas import AgendaOut, ConflictCheckOut, FreeSlotsOut

router = APIRouter(prefix="/calendar", tags=["calendar"])


@router.get("/conflicts", response_model=ConflictCheckOut)
def check_conflicts(
    starts_at: datetime,
    ends_at: datetime,
    exclude_job_id: str | None = None,
    db: Session = Depends(get_db),
    user: User = Depends(current_user),
):
    """Would a job in [starts_at, ends_at) overlap an active job? Both datetimes need an offset."""
    if starts_at.tzinfo is None or ends_at.tzinfo is None:
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, "datetimes must include a timezone offset")
    if ends_at <= starts_at:
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, "ends_at must be after starts_at")
    clashes = find_overlaps(db, user.business_id, starts_at, ends_at, exclude_job_id)
    return {"has_conflict": bool(clashes), "conflicts": clashes}


@router.get("/agenda", response_model=AgendaOut)
def get_agenda(
    date_from: date,
    date_to: date,
    include_cancelled: bool = False,
    db: Session = Depends(get_db),
    user: User = Depends(current_user),
):
    """Jobs per local day (in the business timezone), every day in the range listed."""
    if date_to < date_from:
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, "date_to must not be before date_from")
    if (date_to - date_from).days > 61:
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, "range is limited to 62 days")
    zone = zone_for(user.business.timezone)
    return {
        "timezone": zone.key,
        "days": agenda(db, user.business_id, zone, date_from, date_to, include_cancelled),
    }


@router.get("/free-slots", response_model=FreeSlotsOut)
def get_free_slots(
    day: date = Query(alias="date"),
    duration_minutes: int = Query(60, gt=0, le=24 * 60),
    day_start: time = time(9, 0),
    day_end: time = time(17, 0),
    step_minutes: int = Query(30, gt=0, le=240),
    db: Session = Depends(get_db),
    user: User = Depends(current_user),
):
    """Start times on a local day where a job of `duration_minutes` fits between existing jobs."""
    zone = zone_for(user.business.timezone)
    slots = free_slots(
        db, user.business_id, zone, day, timedelta(minutes=duration_minutes), day_start, day_end,
        timedelta(minutes=step_minutes),
    )
    return {
        "timezone": zone.key,
        "date": day,
        "duration_minutes": duration_minutes,
        "slots": [{"starts_at": s, "ends_at": e} for s, e in slots],
    }
