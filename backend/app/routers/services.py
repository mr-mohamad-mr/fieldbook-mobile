from fastapi import APIRouter, Depends, Response
from sqlalchemy import select
from sqlalchemy.orm import Session

from ..crud import apply_patch, get_owned, soft_delete
from ..database import get_db
from ..deps import current_user
from ..models import Service, User
from ..pagination import PageParams, paginate
from ..schemas import Page, ServiceIn, ServiceOut, ServicePatch

router = APIRouter(prefix="/services", tags=["services"])


@router.post("", response_model=ServiceOut, status_code=201)
def create_service(body: ServiceIn, db: Session = Depends(get_db), user: User = Depends(current_user)):
    obj = Service(business_id=user.business_id, **body.model_dump())
    db.add(obj)
    db.commit()
    return obj


@router.get("", response_model=Page[ServiceOut])
def list_services(params: PageParams = Depends(), db: Session = Depends(get_db), user: User = Depends(current_user)):
    stmt = select(Service).where(Service.business_id == user.business_id, Service.deleted_at.is_(None))
    return paginate(db, stmt.order_by(Service.name, Service.id), params)


@router.get("/{service_id}", response_model=ServiceOut)
def get_service(service_id: str, db: Session = Depends(get_db), user: User = Depends(current_user)):
    return get_owned(db, Service, service_id, user)


@router.patch("/{service_id}", response_model=ServiceOut)
def update_service(
    service_id: str, body: ServicePatch, db: Session = Depends(get_db), user: User = Depends(current_user)
):
    obj = get_owned(db, Service, service_id, user)
    apply_patch(obj, body.model_dump(exclude_unset=True))
    db.commit()
    return obj


@router.delete("/{service_id}", status_code=204)
def delete_service(service_id: str, db: Session = Depends(get_db), user: User = Depends(current_user)):
    soft_delete(db, get_owned(db, Service, service_id, user))
    return Response(status_code=204)
