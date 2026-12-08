"""Offline sync engine: idempotent mutation pushes, last-write-wins conflict handling, change feed.

Conflict policy (documented in the README):
  * A mutation carries `base_version`, the server version the client edited from.
  * base_version == current  -> applied cleanly.
  * base_version <  current  -> the row changed meanwhile. Last write wins: the side with the later
    timestamp (`client_updated_at` vs the row's `updated_at`; ties go to the server) keeps its values.
    Either way the conflict is logged with the fields that differed.
  * base_version >  current  -> rejected, the client is talking about a version we never had.
  * Editing a row that was deleted on the server never resurrects it (server wins); a delete that is
    newer than the server's last edit wins.
  * Status changes are arbitrated by the job state machine, not by time: a legal transition applies,
    an illegal one is rejected with the server's current record.
  * Overlapping bookings made offline are accepted (the work is real) and reported in `overlaps`.
"""
import hashlib
import json
from datetime import datetime, timedelta

from pydantic import ValidationError
from sqlalchemy import select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from .crud import apply_patch
from .models import (
    Customer,
    IdempotencyRecord,
    Job,
    Service,
    SyncConflict,
    SyncCounter,
    User,
    utcnow,
)
from .schemas import (
    CustomerIn,
    CustomerOut,
    CustomerPatch,
    JobIn,
    JobOut,
    JobPatch,
    ServiceIn,
    ServiceOut,
    ServicePatch,
    StatusChangeIn,
)
from .scheduling import find_overlaps, normalize_job_patch
from .state_machine import InvalidTransition, JobStatus, ensure_transition
from .sync_schemas import ConflictInfo, ErrorInfo, MutationIn, MutationResult, SyncRecord

SPECS = {
    "customer": (Customer, CustomerIn, CustomerPatch, CustomerOut),
    "service": (Service, ServiceIn, ServicePatch, ServiceOut),
    "job": (Job, JobIn, JobPatch, JobOut),
}


class Reject(Exception):
    def __init__(self, code: str, message: str, obj=None, entity: str | None = None):
        super().__init__(message)
        self.code, self.message, self.obj, self.entity = code, message, obj, entity


def current_cursor(db: Session, business_id: str) -> int:
    counter = db.get(SyncCounter, business_id)
    return counter.value if counter else 0


def to_record(entity: str, obj) -> SyncRecord:
    out_schema = SPECS[entity][3]
    deleted = obj.deleted_at is not None
    return SyncRecord(
        entity=entity,
        id=obj.id,
        seq=obj.seq,
        version=obj.version,
        updated_at=obj.updated_at,
        deleted_at=obj.deleted_at,
        data=None if deleted else out_schema.model_validate(obj).model_dump(mode="json"),
    )


def _snapshot(entity: str, obj) -> dict:
    return SPECS[entity][3].model_validate(obj).model_dump(mode="json")


def _hash(m: MutationIn) -> str:
    payload = {"entity": m.entity, "op": m.op, "id": m.id, "base_version": m.base_version, "data": m.data}
    return hashlib.sha256(json.dumps(payload, sort_keys=True, default=str).encode()).hexdigest()


def _validation_message(e: ValidationError) -> str:
    return "; ".join(f"{'.'.join(str(p) for p in err['loc']) or 'data'}: {err['msg']}" for err in e.errors())


def _check_fields(schema, data: dict) -> None:
    unknown = sorted(set(data) - set(schema.model_fields))
    if unknown:
        raise Reject("unknown_fields", f"Unknown field(s): {', '.join(unknown)}")


def _validated(schema, data: dict, exclude_unset: bool) -> dict:
    _check_fields(schema, data)
    try:
        return schema.model_validate(data).model_dump(exclude_unset=exclude_unset)
    except ValidationError as e:
        raise Reject("validation_error", _validation_message(e)) from None


def _owned(db: Session, model, obj_id: str, business_id: str):
    obj = db.get(model, obj_id)
    if obj is None or obj.business_id != business_id:
        return None
    return obj


def _live_ref(db: Session, model, ref_id: str, business_id: str, label: str):
    obj = _owned(db, model, ref_id, business_id)
    if obj is None or obj.deleted_at is not None:
        raise Reject("reference_not_found", f"{label} {ref_id} not found")
    return obj


def _log_conflict(db, business_id, m: MutationIn, obj, resolution, reason, fields, before):
    db.add(
        SyncConflict(
            business_id=business_id,
            entity=m.entity,
            entity_id=obj.id,
            idempotency_key=m.idempotency_key,
            resolution=resolution,
            reason=reason,
            fields=fields,
            base_version=m.base_version,
            server_version=obj.version,
            client_updated_at=m.client_updated_at,
            client_data=json.loads(json.dumps(m.data, default=str)),
            server_data=before,
        )
    )
    return ConflictInfo(
        resolution=resolution, reason=reason, fields=fields, base_version=m.base_version, server_version=obj.version
    )


def _lww(obj, m: MutationIn, received_at: datetime) -> str:
    stamp = m.client_updated_at or received_at
    return "client_wins" if stamp > obj.updated_at else "server_wins"


def _job_overlaps(db, obj: Job) -> list[str]:
    if obj.status == JobStatus.cancelled.value:
        return []
    return [j.id for j in find_overlaps(db, obj.business_id, obj.starts_at, obj.ends_at, obj.id)]


def _finish(db, m, obj, status, applied, conflict=None, overlaps=None) -> MutationResult:
    db.flush()  # stamps seq/version so the returned record is final
    return MutationResult(
        idempotency_key=m.idempotency_key,
        status=status,
        applied=applied,
        record=to_record(m.entity, obj),
        conflict=conflict,
        overlaps=overlaps or [],
    )


# ---- operations
def _create(db, business_id, m: MutationIn, received_at) -> MutationResult:
    model, in_schema, _, _ = SPECS[m.entity]
    existing = db.get(model, m.id)
    if existing is not None:
        if existing.business_id != business_id:
            raise Reject("id_taken", "That id is already in use")
        raise Reject("already_exists", f"{m.entity} {m.id} already exists", existing, m.entity)
    data = _validated(in_schema, m.data, exclude_unset=False)
    if m.entity == "job":
        _live_ref(db, Customer, data["customer_id"], business_id, "customer")
        service = _live_ref(db, Service, data["service_id"], business_id, "service")
        if data["ends_at"] is None:
            data["ends_at"] = data["starts_at"] + timedelta(minutes=service.duration_minutes)
    obj = model(id=m.id, business_id=business_id, **data)
    db.add(obj)
    overlaps = []
    if m.entity == "job":
        db.flush()
        overlaps = _job_overlaps(db, obj)
    return _finish(db, m, obj, "applied", True, overlaps=overlaps)


def _stale_gate(db, business_id, m: MutationIn, obj, received_at, fields_differ: list[str], before):
    """Shared update/delete gate. Returns (proceed, conflict, result_if_blocked)."""
    if obj.deleted_at is not None:
        conflict = _log_conflict(db, business_id, m, obj, "server_wins", "deleted_on_server", fields_differ, before)
        return False, conflict
    if m.base_version > obj.version:
        raise Reject("invalid_base_version", f"base_version {m.base_version} is ahead of server version {obj.version}", obj, m.entity)
    if m.base_version == obj.version:
        return True, None
    resolution = _lww(obj, m, received_at)
    conflict = _log_conflict(db, business_id, m, obj, resolution, "version_mismatch", fields_differ, before)
    return resolution == "client_wins", conflict


def _update(db, business_id, m: MutationIn, received_at) -> MutationResult:
    model, _, patch_schema, _ = SPECS[m.entity]
    obj = _owned(db, model, m.id, business_id)
    if obj is None:
        raise Reject("not_found", f"{m.entity} {m.id} not found")
    data = _validated(patch_schema, m.data, exclude_unset=True)
    if not data:
        raise Reject("validation_error", "data: nothing to update")
    if m.entity == "job" and obj.deleted_at is None:
        if data.get("customer_id"):
            _live_ref(db, Customer, data["customer_id"], business_id, "customer")
        if data.get("service_id"):
            _live_ref(db, Service, data["service_id"], business_id, "service")
        try:
            data = normalize_job_patch(obj, data)
        except ValueError as e:
            raise Reject("validation_error", str(e)) from None
    differing = [k for k, v in data.items() if getattr(obj, k) != v]
    before = _snapshot(m.entity, obj) if obj.deleted_at is None else None
    if not differing and obj.deleted_at is None:
        # Nothing the client wants differs from the server: converged, no version bump, no conflict.
        if m.base_version > obj.version:
            raise Reject("invalid_base_version", f"base_version {m.base_version} is ahead of server version {obj.version}", obj, m.entity)
        return _finish(db, m, obj, "applied", False)
    proceed, conflict = _stale_gate(db, business_id, m, obj, received_at, differing, before)
    if not proceed:
        return _finish(db, m, obj, "conflict", False, conflict)
    apply_patch(obj, {k: data[k] for k in differing})
    overlaps = _job_overlaps(db, obj) if m.entity == "job" and ({"starts_at", "ends_at"} & set(differing)) else []
    return _finish(db, m, obj, "applied" if conflict is None else "conflict", True, conflict, overlaps)


def _delete(db, business_id, m: MutationIn, received_at) -> MutationResult:
    model = SPECS[m.entity][0]
    obj = _owned(db, model, m.id, business_id)
    if obj is None:
        raise Reject("not_found", f"{m.entity} {m.id} not found")
    if obj.deleted_at is not None:
        return _finish(db, m, obj, "applied", False)  # already gone: idempotent no-op
    before = _snapshot(m.entity, obj)
    proceed, conflict = _stale_gate(db, business_id, m, obj, received_at, ["deleted_at"], before)
    if not proceed:
        return _finish(db, m, obj, "conflict", False, conflict)
    now = utcnow()
    obj.deleted_at = now
    apply_patch(obj, {})
    return _finish(db, m, obj, "applied" if conflict is None else "conflict", True, conflict)


def _status(db, business_id, m: MutationIn, received_at) -> MutationResult:
    obj = _owned(db, Job, m.id, business_id)
    if obj is None:
        raise Reject("not_found", f"job {m.id} not found")
    data = _validated(StatusChangeIn, m.data, exclude_unset=False)
    target = data["status"]
    before = _snapshot("job", obj) if obj.deleted_at is None else None
    stale = m.base_version is not None and m.base_version < obj.version
    if m.base_version is not None and m.base_version > obj.version:
        raise Reject("invalid_base_version", f"base_version {m.base_version} is ahead of server version {obj.version}", obj, "job")
    if obj.deleted_at is not None:
        conflict = _log_conflict(db, business_id, m, obj, "server_wins", "deleted_on_server", ["status"], None)
        return _finish(db, m, obj, "conflict", False, conflict)
    if JobStatus(obj.status) == target:
        return _finish(db, m, obj, "applied", False)
    try:
        ensure_transition(JobStatus(obj.status), target)
    except InvalidTransition as e:
        if stale:
            _log_conflict(db, business_id, m, obj, "server_wins", "invalid_transition", ["status"], before)
        raise Reject("invalid_transition", str(e), obj, "job") from None
    conflict = _log_conflict(db, business_id, m, obj, "client_wins", "version_mismatch", ["status"], before) if stale else None
    apply_patch(obj, {"status": target.value})
    return _finish(db, m, obj, "applied" if conflict is None else "conflict", True, conflict)


OPS = {"create": _create, "update": _update, "delete": _delete, "status": _status}


def _replay(record: IdempotencyRecord, request_hash: str, m: MutationIn) -> MutationResult:
    if record.request_hash != request_hash:
        return MutationResult(
            idempotency_key=m.idempotency_key,
            status="rejected",
            applied=False,
            error=ErrorInfo(
                code="idempotency_key_reused", message="This key was already used for a different mutation"
            ),
        )
    result = MutationResult.model_validate(record.result)
    result.replayed = True
    return result


def process_mutation(db: Session, user: User, m: MutationIn) -> MutationResult:
    business_id = user.business_id
    request_hash = _hash(m)
    stored = db.get(IdempotencyRecord, (business_id, m.idempotency_key))
    if stored is not None:
        return _replay(stored, request_hash, m)
    received_at = utcnow()
    try:
        result = OPS[m.op](db, business_id, m, received_at)
    except Reject as r:
        result = MutationResult(
            idempotency_key=m.idempotency_key,
            status="rejected",
            applied=False,
            error=ErrorInfo(code=r.code, message=r.message),
            record=to_record(r.entity, r.obj) if r.obj is not None else None,
        )
    db.add(
        IdempotencyRecord(
            business_id=business_id,
            key=m.idempotency_key,
            request_hash=request_hash,
            result=result.model_dump(mode="json"),
        )
    )
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        stored = db.get(IdempotencyRecord, (business_id, m.idempotency_key))
        if stored is None:
            raise
        return _replay(stored, request_hash, m)
    return result


def pull_changes(db: Session, business_id: str, since: int, limit: int) -> tuple[list[SyncRecord], int, bool]:
    rows: list[tuple[int, str, object]] = []
    for entity, (model, *_rest) in SPECS.items():
        stmt = (
            select(model)
            .where(model.business_id == business_id, model.seq > since)
            .order_by(model.seq)
            .limit(limit + 1)
        )
        rows.extend((obj.seq, entity, obj) for obj in db.scalars(stmt))
    rows.sort(key=lambda r: r[0])
    has_more = len(rows) > limit
    rows = rows[:limit]
    records = [to_record(entity, obj) for _, entity, obj in rows]
    cursor = records[-1].seq if records else since
    return records, cursor, has_more
