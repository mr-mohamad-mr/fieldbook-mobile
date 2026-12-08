from datetime import datetime, timedelta

from fastapi import APIRouter, Depends, HTTPException, Query, Response, status
from sqlalchemy import select
from sqlalchemy.orm import Session

from ..crud import apply_patch, get_owned, soft_delete
from ..database import get_db
from ..deps import current_user
from ..models import Customer, Job, Service, User
from ..pagination import PageParams, paginate
from ..scheduling import find_overlaps, normalize_job_patch
from ..schemas import JobIn, JobOut, JobPatch, Page, StatusChangeIn
from ..state_machine import InvalidTransition, JobStatus, ensure_transition

router = APIRouter(prefix="/jobs", tags=["jobs"])


def _reject_overlap(db, user, starts, ends, exclude_id):
    clashes = find_overlaps(db, user.business_id, starts, ends, exclude_id)
    if clashes:
        raise HTTPException(
            status.HTTP_409_CONFLICT,
            detail={
                "message": "The time slot overlaps another job",
                "conflicting_job_ids": [j.id for j in clashes],
            },
        )


@router.post("", response_model=JobOut, status_code=201)
def create_job(
    body: JobIn,
    allow_overlap: bool = Query(False, description="Book even if the slot overlaps another active job"),
    db: Session = Depends(get_db),
    user: User = Depends(current_user),
):
    get_owned(db, Customer, body.customer_id, user)
    service = get_owned(db, Service, body.service_id, user)
    data = body.model_dump()
    if data["ends_at"] is None:
        data["ends_at"] = body.starts_at + timedelta(minutes=service.duration_minutes)
    if not allow_overlap:
        _reject_overlap(db, user, data["starts_at"], data["ends_at"], None)
    obj = Job(business_id=user.business_id, **data)
    db.add(obj)
    db.commit()
    return obj


@router.get("", response_model=Page[JobOut])
def list_jobs(
    status_filter: JobStatus | None = Query(None, alias="status"),
    customer_id: str | None = None,
    starts_from: datetime | None = Query(None, description="Jobs starting at or after (tz-aware)"),
    starts_to: datetime | None = Query(None, description="Jobs starting before (tz-aware)"),
    params: PageParams = Depends(),
    db: Session = Depends(get_db),
    user: User = Depends(current_user),
):
    stmt = select(Job).where(Job.business_id == user.business_id, Job.deleted_at.is_(None))
    if status_filter:
        stmt = stmt.where(Job.status == status_filter.value)
    if customer_id:
        stmt = stmt.where(Job.customer_id == customer_id)
    if starts_from:
        stmt = stmt.where(Job.starts_at >= starts_from)
    if starts_to:
        stmt = stmt.where(Job.starts_at < starts_to)
    return paginate(db, stmt.order_by(Job.starts_at, Job.id), params)


@router.get("/{job_id}", response_model=JobOut)
def get_job(job_id: str, db: Session = Depends(get_db), user: User = Depends(current_user)):
    return get_owned(db, Job, job_id, user)


@router.patch("/{job_id}", response_model=JobOut)
def update_job(
    job_id: str,
    body: JobPatch,
    allow_overlap: bool = Query(False, description="Save even if the new slot overlaps another active job"),
    db: Session = Depends(get_db),
    user: User = Depends(current_user),
):
    obj = get_owned(db, Job, job_id, user)
    data = body.model_dump(exclude_unset=True)
    if data.get("customer_id"):
        get_owned(db, Customer, data["customer_id"], user)
    if data.get("service_id"):
        get_owned(db, Service, data["service_id"], user)
    try:
        data = normalize_job_patch(obj, data)
    except ValueError as e:
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, str(e)) from None
    if not allow_overlap and ({"starts_at", "ends_at"} & data.keys()) and obj.status != JobStatus.cancelled.value:
        _reject_overlap(db, user, data.get("starts_at", obj.starts_at), data.get("ends_at", obj.ends_at), obj.id)
    apply_patch(obj, data)
    db.commit()
    return obj


@router.post("/{job_id}/status", response_model=JobOut)
def change_status(job_id: str, body: StatusChangeIn, db: Session = Depends(get_db), user: User = Depends(current_user)):
    obj = get_owned(db, Job, job_id, user)
    try:
        ensure_transition(JobStatus(obj.status), body.status)
    except InvalidTransition as e:
        raise HTTPException(status.HTTP_409_CONFLICT, str(e)) from None
    apply_patch(obj, {"status": body.status.value})
    db.commit()
    return obj


@router.delete("/{job_id}", status_code=204)
def delete_job(job_id: str, db: Session = Depends(get_db), user: User = Depends(current_user)):
    soft_delete(db, get_owned(db, Job, job_id, user))
    return Response(status_code=204)
