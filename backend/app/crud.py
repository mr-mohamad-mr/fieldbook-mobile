"""Shared helpers for tenant-scoped, soft-deleting resources."""
from fastapi import HTTPException, status
from sqlalchemy.orm import Session

from .models import User, utcnow


def get_owned(db: Session, model, obj_id: str, user: User):
    obj = db.get(model, obj_id)
    if obj is None or obj.business_id != user.business_id or obj.deleted_at is not None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, f"{model.__name__} not found")
    return obj


def apply_patch(obj, data: dict) -> None:
    for k, v in data.items():
        setattr(obj, k, v)
    obj.version += 1
    obj.updated_at = utcnow()


def soft_delete(db: Session, obj) -> None:
    now = utcnow()
    obj.deleted_at = now
    obj.updated_at = now
    obj.version += 1
    db.commit()
