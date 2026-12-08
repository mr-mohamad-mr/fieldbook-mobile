from datetime import date, datetime, time, timedelta, timezone

import pytest
from sqlalchemy import select

from app.models import Business, Customer, Job, Service
from app.scheduling import (
    agenda,
    find_overlaps,
    free_slots,
    local_day_bounds,
    normalize_job_patch,
    zone_for,
)

UTC = timezone.utc
T0 = datetime(2026, 3, 2, 9, 0, tzinfo=UTC)


@pytest.fixture()
def world(db_session):
    biz = Business(name="B", timezone="UTC")
    db_session.add(biz)
    db_session.flush()
    cust = Customer(business_id=biz.id, name="C")
    svc = Service(business_id=biz.id, name="S", duration_minutes=60)
    db_session.add_all([cust, svc])
    db_session.flush()
    return biz, cust, svc


def add_job(db, world, start, minutes=60, status="scheduled", deleted=False):
    biz, cust, svc = world
    job = Job(
        business_id=biz.id, customer_id=cust.id, service_id=svc.id, starts_at=start,
        ends_at=start + timedelta(minutes=minutes), status=status,
        deleted_at=datetime.now(UTC) if deleted else None,
    )
    db.add(job)
    db.flush()
    return job


def test_overlap_detects_partial_overlap(db_session, world):
    add_job(db_session, world, T0)
    assert len(find_overlaps(db_session, world[0].id, T0 + timedelta(minutes=30), T0 + timedelta(minutes=90))) == 1


def test_overlap_detects_containment_both_ways(db_session, world):
    add_job(db_session, world, T0, 120)
    assert find_overlaps(db_session, world[0].id, T0 + timedelta(minutes=30), T0 + timedelta(minutes=60))
    assert find_overlaps(db_session, world[0].id, T0 - timedelta(hours=1), T0 + timedelta(hours=5))


def test_back_to_back_is_not_an_overlap(db_session, world):
    add_job(db_session, world, T0)
    assert find_overlaps(db_session, world[0].id, T0 + timedelta(hours=1), T0 + timedelta(hours=2)) == []
    assert find_overlaps(db_session, world[0].id, T0 - timedelta(hours=1), T0) == []


def test_cancelled_and_deleted_jobs_do_not_block(db_session, world):
    add_job(db_session, world, T0, status="cancelled")
    add_job(db_session, world, T0, deleted=True)
    assert find_overlaps(db_session, world[0].id, T0, T0 + timedelta(hours=1)) == []


def test_completed_job_still_occupies_slot(db_session, world):
    add_job(db_session, world, T0, status="completed")
    assert find_overlaps(db_session, world[0].id, T0, T0 + timedelta(hours=1))


def test_exclude_job_id_ignores_itself(db_session, world):
    job = add_job(db_session, world, T0)
    assert find_overlaps(db_session, world[0].id, T0, T0 + timedelta(hours=1), exclude_job_id=job.id) == []


def test_overlap_is_scoped_to_business(db_session, world):
    add_job(db_session, world, T0)
    assert find_overlaps(db_session, "another-business", T0, T0 + timedelta(hours=1)) == []


def test_overlap_compares_across_timezone_offsets(db_session, world):
    add_job(db_session, world, T0)  # 09:00 UTC
    plus3 = timezone(timedelta(hours=3))
    start = datetime(2026, 3, 2, 12, 30, tzinfo=plus3)  # 09:30 UTC
    assert find_overlaps(db_session, world[0].id, start, start + timedelta(hours=1))


def test_normalize_keeps_duration_when_only_start_moves(db_session, world):
    job = add_job(db_session, world, T0, 90)
    out = normalize_job_patch(job, {"starts_at": T0 + timedelta(days=1)})
    assert out["ends_at"] - out["starts_at"] == timedelta(minutes=90)


def test_normalize_rejects_inverted_interval(db_session, world):
    job = add_job(db_session, world, T0)
    with pytest.raises(ValueError):
        normalize_job_patch(job, {"ends_at": T0 - timedelta(minutes=1)})


def test_normalize_leaves_other_fields_alone(db_session, world):
    job = add_job(db_session, world, T0)
    assert normalize_job_patch(job, {"notes": "x"}) == {"notes": "x"}


def test_zone_for_falls_back_to_utc():
    assert zone_for("Not/AZone").key == "UTC"
    assert zone_for("Asia/Tehran").key == "Asia/Tehran"


def test_local_day_bounds_use_the_zone():
    start, end = local_day_bounds(date(2026, 3, 2), zone_for("Asia/Tehran"))
    assert start == datetime(2026, 3, 1, 20, 30, tzinfo=UTC)
    assert end - start == timedelta(hours=24)


def test_local_day_bounds_dst_day_is_23_hours():
    start, end = local_day_bounds(date(2026, 3, 8), zone_for("America/New_York"))
    assert end - start == timedelta(hours=23)


def test_agenda_groups_by_local_day(db_session, world):
    tehran = zone_for("Asia/Tehran")
    add_job(db_session, world, datetime(2026, 3, 2, 21, 0, tzinfo=UTC))  # 00:30 on the 3rd in Tehran
    add_job(db_session, world, datetime(2026, 3, 2, 6, 0, tzinfo=UTC))  # 09:30 on the 2nd
    days = agenda(db_session, world[0].id, tehran, date(2026, 3, 2), date(2026, 3, 3), False)
    assert [(d["date"], len(d["jobs"])) for d in days] == [(date(2026, 3, 2), 1), (date(2026, 3, 3), 1)]


def test_agenda_lists_empty_days_and_hides_cancelled(db_session, world):
    add_job(db_session, world, T0, status="cancelled")
    days = agenda(db_session, world[0].id, zone_for("UTC"), date(2026, 3, 2), date(2026, 3, 4), False)
    assert [len(d["jobs"]) for d in days] == [0, 0, 0]
    days = agenda(db_session, world[0].id, zone_for("UTC"), date(2026, 3, 2), date(2026, 3, 4), True)
    assert [len(d["jobs"]) for d in days] == [1, 0, 0]


def test_free_slots_skip_busy_time(db_session, world):
    add_job(db_session, world, T0 + timedelta(hours=1), 60)  # 10:00-11:00
    slots = free_slots(
        db_session, world[0].id, zone_for("UTC"), date(2026, 3, 2), timedelta(hours=1),
        time(9), time(12), timedelta(minutes=30),
    )
    starts = [s.strftime("%H:%M") for s, _ in slots]
    assert starts == ["09:00", "11:00"]


def test_free_slots_empty_for_inverted_window(db_session, world):
    assert free_slots(
        db_session, world[0].id, zone_for("UTC"), date(2026, 3, 2), timedelta(hours=1),
        time(17), time(9), timedelta(minutes=30),
    ) == []


def test_free_slots_returns_local_offsets(db_session, world):
    slots = free_slots(
        db_session, world[0].id, zone_for("Asia/Tehran"), date(2026, 3, 2), timedelta(hours=1),
        time(9), time(10), timedelta(minutes=30),
    )
    assert slots[0][0].utcoffset() == timedelta(hours=3, minutes=30)
    assert len(slots) == 1
