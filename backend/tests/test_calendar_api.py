from datetime import timedelta

from conftest import T0, iso, make_job


def test_overlapping_job_is_rejected_with_conflicting_ids(client, auth, customer, service):
    first = make_job(client, auth, customer, service)
    r = client.post(
        "/jobs",
        json={"customer_id": customer["id"], "service_id": service["id"], "starts_at": iso(T0 + timedelta(minutes=30))},
        headers=auth,
    )
    assert r.status_code == 409
    assert r.json()["detail"]["conflicting_job_ids"] == [first["id"]]


def test_allow_overlap_flag_books_anyway(client, auth, customer, service):
    make_job(client, auth, customer, service)
    r = client.post(
        "/jobs?allow_overlap=true",
        json={"customer_id": customer["id"], "service_id": service["id"], "starts_at": iso(T0)},
        headers=auth,
    )
    assert r.status_code == 201


def test_back_to_back_booking_is_fine(client, auth, customer, service):
    make_job(client, auth, customer, service)
    make_job(client, auth, customer, service, start=T0 + timedelta(hours=1))


def test_default_duration_participates_in_overlap_check(client, auth, customer, service):
    make_job(client, auth, customer, service, start=T0 + timedelta(minutes=60), minutes=30)
    # service is 90 minutes: starting at T0 runs into the job at T0+60
    r = client.post(
        "/jobs", json={"customer_id": customer["id"], "service_id": service["id"], "starts_at": iso(T0)}, headers=auth
    )
    assert r.status_code == 409


def test_other_business_jobs_do_not_conflict(client, auth, other_auth, customer, service):
    make_job(client, auth, customer, service)
    c2 = client.post("/customers", json={"name": "X"}, headers=other_auth).json()
    s2 = client.post("/services", json={"name": "Y", "duration_minutes": 30}, headers=other_auth).json()
    make_job(client, other_auth, c2, s2)


def test_moving_job_onto_another_is_rejected(client, auth, customer, service):
    make_job(client, auth, customer, service)
    second = make_job(client, auth, customer, service, start=T0 + timedelta(hours=3))
    r = client.patch(f"/jobs/{second['id']}", json={"starts_at": iso(T0 + timedelta(minutes=15))}, headers=auth)
    assert r.status_code == 409


def test_updating_a_job_in_place_does_not_conflict_with_itself(client, auth, customer, service):
    job = make_job(client, auth, customer, service)
    r = client.patch(f"/jobs/{job['id']}", json={"ends_at": iso(T0 + timedelta(minutes=90))}, headers=auth)
    assert r.status_code == 200


def test_editing_notes_skips_the_overlap_check(client, auth, customer, service):
    make_job(client, auth, customer, service)
    other = client.post(
        "/jobs?allow_overlap=true",
        json={"customer_id": customer["id"], "service_id": service["id"], "starts_at": iso(T0)},
        headers=auth,
    ).json()
    assert client.patch(f"/jobs/{other['id']}", json={"notes": "bring ladder"}, headers=auth).status_code == 200


def test_cancelled_job_frees_its_slot(client, auth, customer, service):
    job = make_job(client, auth, customer, service)
    client.post(f"/jobs/{job['id']}/status", json={"status": "cancelled"}, headers=auth)
    make_job(client, auth, customer, service)


def test_deleted_job_frees_its_slot(client, auth, customer, service):
    job = make_job(client, auth, customer, service)
    client.delete(f"/jobs/{job['id']}", headers=auth)
    make_job(client, auth, customer, service)


def test_check_endpoint_reports_conflicts(client, auth, customer, service):
    job = make_job(client, auth, customer, service)
    r = client.get("/calendar/conflicts", params={"starts_at": iso(T0), "ends_at": iso(T0 + timedelta(hours=2))}, headers=auth)
    body = r.json()
    assert body["has_conflict"] is True and [j["id"] for j in body["conflicts"]] == [job["id"]]


def test_check_endpoint_clear_slot(client, auth, customer, service):
    make_job(client, auth, customer, service)
    r = client.get(
        "/calendar/conflicts",
        params={"starts_at": iso(T0 + timedelta(hours=1)), "ends_at": iso(T0 + timedelta(hours=2))},
        headers=auth,
    )
    assert r.json() == {"has_conflict": False, "conflicts": []}


def test_check_endpoint_exclude_job(client, auth, customer, service):
    job = make_job(client, auth, customer, service)
    r = client.get(
        "/calendar/conflicts",
        params={"starts_at": iso(T0), "ends_at": iso(T0 + timedelta(hours=1)), "exclude_job_id": job["id"]},
        headers=auth,
    )
    assert r.json()["has_conflict"] is False


def test_check_endpoint_validates_input(client, auth):
    naive = client.get("/calendar/conflicts", params={"starts_at": "2026-03-02T09:00:00", "ends_at": "2026-03-02T10:00:00"}, headers=auth)
    assert naive.status_code == 422
    inverted = client.get("/calendar/conflicts", params={"starts_at": iso(T0), "ends_at": iso(T0 - timedelta(hours=1))}, headers=auth)
    assert inverted.status_code == 422


def test_calendar_requires_auth(client):
    assert client.get("/calendar/agenda", params={"date_from": "2026-03-02", "date_to": "2026-03-02"}).status_code == 401


def test_agenda_uses_business_timezone(client, auth, customer, service):
    # business timezone is Asia/Tehran (UTC+3:30): 21:00 UTC on Mar 2 is 00:30 on Mar 3 locally
    make_job(client, auth, customer, service, start=T0.replace(hour=21))
    r = client.get("/calendar/agenda", params={"date_from": "2026-03-02", "date_to": "2026-03-03"}, headers=auth)
    body = r.json()
    assert body["timezone"] == "Asia/Tehran"
    assert [(d["date"], len(d["jobs"])) for d in body["days"]] == [("2026-03-02", 0), ("2026-03-03", 1)]


def test_agenda_range_validation(client, auth):
    assert client.get("/calendar/agenda", params={"date_from": "2026-03-05", "date_to": "2026-03-01"}, headers=auth).status_code == 422
    assert client.get("/calendar/agenda", params={"date_from": "2026-01-01", "date_to": "2026-06-01"}, headers=auth).status_code == 422


def test_agenda_include_cancelled(client, auth, customer, service):
    job = make_job(client, auth, customer, service)
    client.post(f"/jobs/{job['id']}/status", json={"status": "cancelled"}, headers=auth)
    p = {"date_from": "2026-03-02", "date_to": "2026-03-02"}
    assert client.get("/calendar/agenda", params=p, headers=auth).json()["days"][0]["jobs"] == []
    shown = client.get("/calendar/agenda", params={**p, "include_cancelled": True}, headers=auth).json()
    assert len(shown["days"][0]["jobs"]) == 1


def test_free_slots_endpoint(client, auth, customer, service):
    # Tehran: job 09:00 UTC = 12:30 local
    make_job(client, auth, customer, service)
    r = client.get(
        "/calendar/free-slots",
        params={"date": "2026-03-02", "duration_minutes": 60, "day_start": "12:00", "day_end": "15:00", "step_minutes": 30},
        headers=auth,
    )
    body = r.json()
    starts = [s["starts_at"][11:16] for s in body["slots"]]
    assert starts == ["13:30", "14:00"]
    assert body["slots"][0]["starts_at"].endswith("+03:30")


def test_free_slots_validation(client, auth):
    r = client.get("/calendar/free-slots", params={"date": "2026-03-02", "duration_minutes": 0}, headers=auth)
    assert r.status_code == 422
