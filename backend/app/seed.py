"""Demo data for local development: `python -m app.seed`.

Creates one demo business with a login, customers, services and a week of jobs around today
(past jobs completed or cancelled, today's jobs in progress, future jobs scheduled). Idempotent:
running it again leaves an existing demo account untouched unless `--reset` is passed.

The demo password below is for local demos only and is printed on purpose; never reuse it.
"""

from __future__ import annotations

import argparse
from datetime import datetime, timedelta, timezone

from sqlalchemy import select
from sqlalchemy.orm import Session

from .models import Business, Customer, Job, Service, SyncConflict, SyncCounter, IdempotencyRecord, User
from .security import hash_password
from .state_machine import JobStatus

DEMO_EMAIL = "demo@fieldbook.example.com"
DEMO_PASSWORD = "demo-password-123"
DEMO_BUSINESS = "Riverside Plumbing & Heating"

CUSTOMERS = [
    ("Dana Rivers", "555-0101", "dana.rivers@example.com", "12 Mill Lane", "Gate code 4411"),
    ("Omar Haddad", "555-0102", "omar.haddad@example.com", "48 Harbour Road", None),
    ("Priya Nair", "555-0103", "priya.nair@example.com", "7 Elm Court", "Has a dog; knock loudly"),
    ("Lucas Meyer", "555-0104", None, "201 Station Street, Flat 3", None),
    ("Sofia Alvarez", "555-0105", "sofia.alvarez@example.com", "9 Orchard Way", "Prefers morning visits"),
    ("Tom Whitfield", "555-0106", "tom.whitfield@example.com", "33 Quarry Hill", None),
]

SERVICES = [
    ("Boiler service", "Annual safety check and service", 60, 9500),
    ("Leak repair", "Locate and repair a leaking pipe or joint", 90, 14000),
    ("Radiator install", "Fit one radiator including valves", 120, 21000),
    ("Emergency call-out", "Same-day attendance", 45, 18000),
]

# (customer index, service index, day offset, start hour, minutes override, status, location, notes)
JOBS = [
    (0, 0, -3, 9, None, JobStatus.completed, None, "Replaced pressure valve"),
    (1, 1, -3, 13, None, JobStatus.completed, None, None),
    (2, 3, -2, 10, None, JobStatus.cancelled, None, "Customer fixed it themselves"),
    (3, 2, -1, 9, None, JobStatus.completed, None, None),
    (4, 0, -1, 14, None, JobStatus.completed, None, None),
    (0, 1, 0, 9, None, JobStatus.completed, None, None),
    (1, 0, 0, 11, None, JobStatus.in_progress, None, "Arrived 11:05"),
    (5, 3, 0, 14, None, JobStatus.en_route, None, None),
    (2, 2, 1, 9, None, JobStatus.scheduled, None, "Needs two 600mm radiators"),
    (3, 1, 1, 13, None, JobStatus.scheduled, "Flat 3, side entrance", None),
    (4, 0, 2, 10, None, JobStatus.scheduled, None, None),
    (5, 2, 3, 9, 150, JobStatus.scheduled, None, "Long job: allow 2.5 hours"),
    (0, 3, 4, 16, None, JobStatus.scheduled, None, None),
]


def seed_demo(db: Session, today: datetime | None = None, reset: bool = False) -> dict:
    """Create the demo account and data. Returns a summary; `created` is False if it already existed."""
    existing = db.scalar(select(User).where(User.email == DEMO_EMAIL))
    if existing is not None:
        if not reset:
            return {"created": False, "email": DEMO_EMAIL, "business_id": existing.business_id}
        _wipe(db, existing.business_id)

    today = (today or datetime.now(timezone.utc)).replace(hour=0, minute=0, second=0, microsecond=0)
    business = Business(name=DEMO_BUSINESS, timezone="UTC")
    user = User(
        business=business,
        email=DEMO_EMAIL,
        full_name="Demo Owner",
        password_hash=hash_password(DEMO_PASSWORD),
    )
    db.add_all([business, user])
    db.flush()

    customers = [
        Customer(business_id=business.id, name=n, phone=p, email=e, address=a, notes=no)
        for n, p, e, a, no in CUSTOMERS
    ]
    services = [
        Service(business_id=business.id, name=n, description=d, duration_minutes=m, price_cents=c)
        for n, d, m, c in SERVICES
    ]
    db.add_all(customers + services)
    db.flush()

    jobs = []
    for ci, si, day, hour, minutes, status, location, notes in JOBS:
        start = today + timedelta(days=day, hours=hour)
        length = minutes or services[si].duration_minutes
        jobs.append(
            Job(
                business_id=business.id,
                customer_id=customers[ci].id,
                service_id=services[si].id,
                title=services[si].name,
                status=status.value,
                starts_at=start,
                ends_at=start + timedelta(minutes=length),
                location=location or customers[ci].address,
                notes=notes,
            )
        )
    db.add_all(jobs)
    db.commit()
    return {
        "created": True,
        "email": DEMO_EMAIL,
        "business_id": business.id,
        "customers": len(customers),
        "services": len(services),
        "jobs": len(jobs),
    }


def _wipe(db: Session, business_id: str) -> None:
    for model in (Job, Customer, Service, SyncConflict, IdempotencyRecord, SyncCounter, User):
        for row in db.scalars(select(model).where(model.business_id == business_id)).all():
            db.delete(row)
    db.flush()
    biz = db.get(Business, business_id)
    if biz is not None:
        db.delete(biz)
    db.flush()


def main() -> None:
    from .database import SessionLocal

    parser = argparse.ArgumentParser(description="Seed FieldBook demo data")
    parser.add_argument("--reset", action="store_true", help="delete and recreate the demo business")
    args = parser.parse_args()
    with SessionLocal() as db:
        result = seed_demo(db, reset=args.reset)
    if result["created"]:
        print(
            f"Seeded {result['customers']} customers, {result['services']} services, {result['jobs']} jobs.\n"
            f"Login: {DEMO_EMAIL} / {DEMO_PASSWORD}  (local demo only)"
        )
    else:
        print(f"Demo business already exists ({DEMO_EMAIL}); use --reset to recreate it.")


if __name__ == "__main__":
    main()
