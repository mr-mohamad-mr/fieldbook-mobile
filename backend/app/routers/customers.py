from fastapi import APIRouter, Depends, Query, Response
from sqlalchemy import or_, select
from sqlalchemy.orm import Session

from ..crud import apply_patch, get_owned, soft_delete
from ..database import get_db
from ..deps import current_user
from ..models import Customer, User
from ..pagination import PageParams, paginate
from ..schemas import CustomerIn, CustomerOut, CustomerPatch, Page

router = APIRouter(prefix="/customers", tags=["customers"])


@router.post("", response_model=CustomerOut, status_code=201)
def create_customer(body: CustomerIn, db: Session = Depends(get_db), user: User = Depends(current_user)):
    obj = Customer(business_id=user.business_id, **body.model_dump())
    db.add(obj)
    db.commit()
    return obj


@router.get("", response_model=Page[CustomerOut])
def list_customers(
    q: str | None = Query(None, description="Search name, phone or email"),
    params: PageParams = Depends(),
    db: Session = Depends(get_db),
    user: User = Depends(current_user),
):
    stmt = select(Customer).where(Customer.business_id == user.business_id, Customer.deleted_at.is_(None))
    if q:
        like = f"%{q}%"
        stmt = stmt.where(or_(Customer.name.ilike(like), Customer.phone.ilike(like), Customer.email.ilike(like)))
    return paginate(db, stmt.order_by(Customer.name, Customer.id), params)


@router.get("/{customer_id}", response_model=CustomerOut)
def get_customer(customer_id: str, db: Session = Depends(get_db), user: User = Depends(current_user)):
    return get_owned(db, Customer, customer_id, user)


@router.patch("/{customer_id}", response_model=CustomerOut)
def update_customer(
    customer_id: str, body: CustomerPatch, db: Session = Depends(get_db), user: User = Depends(current_user)
):
    obj = get_owned(db, Customer, customer_id, user)
    apply_patch(obj, body.model_dump(exclude_unset=True))
    db.commit()
    return obj


@router.delete("/{customer_id}", status_code=204)
def delete_customer(customer_id: str, db: Session = Depends(get_db), user: User = Depends(current_user)):
    soft_delete(db, get_owned(db, Customer, customer_id, user))
    return Response(status_code=204)
