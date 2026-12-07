import math

from fastapi import Query
from sqlalchemy import Select, func, select
from sqlalchemy.orm import Session

from .config import get_settings


class PageParams:
    def __init__(self, page: int = Query(1, ge=1), page_size: int | None = Query(None, ge=1)):
        s = get_settings()
        self.page = page
        self.page_size = min(page_size or s.default_page_size, s.max_page_size)


def paginate(db: Session, stmt: Select, params: PageParams) -> dict:
    total = db.scalar(select(func.count()).select_from(stmt.order_by(None).subquery())) or 0
    items = db.scalars(stmt.limit(params.page_size).offset((params.page - 1) * params.page_size)).all()
    return {
        "items": items,
        "total": total,
        "page": params.page,
        "page_size": params.page_size,
        "pages": math.ceil(total / params.page_size) if total else 0,
    }
