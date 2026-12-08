from fastapi import APIRouter, Depends, HTTPException, Query, status
from sqlalchemy import select
from sqlalchemy.orm import Session

from ..database import get_db
from ..deps import current_user
from ..models import SyncConflict, User, utcnow
from ..pagination import PageParams, paginate
from ..schemas import Page
from ..sync import current_cursor, process_mutation, pull_changes
from ..sync_schemas import ChangesOut, ConflictOut, PushIn, PushOut

router = APIRouter(prefix="/sync", tags=["sync"])


@router.post("/push", response_model=PushOut)
def push(body: PushIn, db: Session = Depends(get_db), user: User = Depends(current_user)):
    """Apply queued offline mutations in order. Each is atomic and idempotent by `idempotency_key`."""
    results = [process_mutation(db, user, m) for m in body.mutations]
    return PushOut(results=results, cursor=current_cursor(db, user.business_id))


@router.get("/changes", response_model=ChangesOut)
def changes(
    since: int = Query(0, ge=0, description="Cursor from the previous pull; 0 for a full sync"),
    limit: int = Query(200, ge=1, le=1000),
    db: Session = Depends(get_db),
    user: User = Depends(current_user),
):
    """Everything that changed after `since`, soft-deleted rows included as tombstones."""
    if since > current_cursor(db, user.business_id):
        raise HTTPException(
            status.HTTP_409_CONFLICT,
            detail={"code": "cursor_ahead", "message": "Cursor is ahead of the server; discard local data and run a full sync"},
        )
    records, cursor, has_more = pull_changes(db, user.business_id, since, limit)
    return ChangesOut(changes=records, cursor=cursor, has_more=has_more, server_time=utcnow())


@router.get("/conflicts", response_model=Page[ConflictOut])
def conflicts(
    entity_id: str | None = None,
    params: PageParams = Depends(),
    db: Session = Depends(get_db),
    user: User = Depends(current_user),
):
    """Audit log of conflicts the engine resolved or refused, newest first."""
    stmt = select(SyncConflict).where(SyncConflict.business_id == user.business_id)
    if entity_id:
        stmt = stmt.where(SyncConflict.entity_id == entity_id)
    return paginate(db, stmt.order_by(SyncConflict.created_at.desc(), SyncConflict.id), params)
