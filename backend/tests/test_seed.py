from datetime import datetime, timezone

from sqlalchemy import func, select

from app.models import Business, Customer, Job
from app.seed import DEMO_EMAIL, DEMO_PASSWORD, seed_demo
from app.state_machine import JobStatus

NOW = datetime(2026, 12, 9, 15, 0, tzinfo=timezone.utc)


def test_seed_creates_demo_data(db_session):
    r = seed_demo(db_session, today=NOW)
    assert r["created"] is True
    assert (r["customers"], r["services"], r["jobs"]) == (6, 4, 13)
    assert db_session.scalar(select(func.count()).select_from(Job)) == 13


def test_seed_is_idempotent(db_session):
    seed_demo(db_session, today=NOW)
    r = seed_demo(db_session, today=NOW)
    assert r["created"] is False
    assert db_session.scalar(select(func.count()).select_from(Business)) == 1
    assert db_session.scalar(select(func.count()).select_from(Customer)) == 6


def test_seed_reset_recreates(db_session):
    first = seed_demo(db_session, today=NOW)
    second = seed_demo(db_session, today=NOW, reset=True)
    assert second["created"] is True
    assert second["business_id"] != first["business_id"]
    assert db_session.scalar(select(func.count()).select_from(Business)) == 1
    assert db_session.scalar(select(func.count()).select_from(Job)) == 13


def test_seed_login_works_via_api(client, db_session):
    seed_demo(db_session, today=NOW)
    r = client.post("/auth/login", json={"email": DEMO_EMAIL, "password": DEMO_PASSWORD})
    assert r.status_code == 200
    h = {"Authorization": f"Bearer {r.json()['access_token']}"}
    jobs = client.get("/jobs?page_size=100", headers=h).json()
    assert jobs["total"] == 13


def test_seed_statuses_follow_the_timeline(db_session):
    seed_demo(db_session, today=NOW)
    jobs = db_session.scalars(select(Job)).all()
    day0 = NOW.replace(hour=0)
    for j in jobs:
        if j.starts_at < day0:
            assert j.status in (JobStatus.completed.value, JobStatus.cancelled.value)
        if j.starts_at >= day0.replace(day=day0.day + 1):
            assert j.status == JobStatus.scheduled.value


def test_seed_has_no_overlapping_active_jobs(db_session):
    seed_demo(db_session, today=NOW)
    jobs = [j for j in db_session.scalars(select(Job)).all() if j.status != JobStatus.cancelled.value]
    jobs.sort(key=lambda j: j.starts_at)
    for a, b in zip(jobs, jobs[1:]):
        assert a.ends_at <= b.starts_at, (a.title, b.title)
