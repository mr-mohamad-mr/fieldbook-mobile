from datetime import datetime, timedelta, timezone

START = "2026-12-10T09:00:00+03:30"


def make_job(client, auth, customer, service, **over):
    body = {"customer_id": customer["id"], "service_id": service["id"], "starts_at": START, **over}
    return client.post("/jobs", json=body, headers=auth)


def test_create_defaults_end_from_service_duration(client, auth, customer, service):
    r = make_job(client, auth, customer, service)
    assert r.status_code == 201, r.text
    j = r.json()
    assert j["status"] == "scheduled" and j["version"] == 1
    s = datetime.fromisoformat(j["starts_at"])
    e = datetime.fromisoformat(j["ends_at"])
    assert e - s == timedelta(minutes=90)
    assert s == datetime(2026, 12, 10, 5, 30, tzinfo=timezone.utc)  # stored as UTC


def test_explicit_end_and_validation(client, auth, customer, service):
    r = make_job(client, auth, customer, service, ends_at="2026-12-10T10:00:00+03:30")
    assert r.status_code == 201
    assert make_job(client, auth, customer, service, ends_at=START).status_code == 422
    assert make_job(client, auth, customer, service, ends_at="2026-12-10T08:00:00+03:30").status_code == 422
    assert make_job(client, auth, customer, service, starts_at="2026-12-10T09:00:00").status_code == 422


def test_foreign_or_missing_refs_rejected(client, auth, other_auth, customer, service):
    assert make_job(client, other_auth, customer, service).status_code == 404
    assert make_job(client, auth, {"id": "nope"}, service).status_code == 404
    assert make_job(client, auth, customer, {"id": "nope"}).status_code == 404


def test_full_status_flow(client, auth, customer, service):
    jid = make_job(client, auth, customer, service).json()["id"]
    for target, version in (("en_route", 2), ("in_progress", 3), ("completed", 4)):
        r = client.post(f"/jobs/{jid}/status", json={"status": target}, headers=auth)
        assert r.status_code == 200, r.text
        assert r.json()["status"] == target and r.json()["version"] == version


def test_invalid_transitions_return_409(client, auth, customer, service):
    jid = make_job(client, auth, customer, service).json()["id"]
    r = client.post(f"/jobs/{jid}/status", json={"status": "completed"}, headers=auth)
    assert r.status_code == 409 and "scheduled" in r.json()["detail"]
    client.post(f"/jobs/{jid}/status", json={"status": "cancelled"}, headers=auth)
    assert client.post(f"/jobs/{jid}/status", json={"status": "scheduled"}, headers=auth).status_code == 409
    assert client.get(f"/jobs/{jid}", headers=auth).json()["status"] == "cancelled"


def test_unknown_status_422(client, auth, customer, service):
    jid = make_job(client, auth, customer, service).json()["id"]
    assert client.post(f"/jobs/{jid}/status", json={"status": "teleported"}, headers=auth).status_code == 422


def test_patch_moves_start_keeping_duration(client, auth, customer, service):
    j = make_job(client, auth, customer, service).json()
    r = client.patch(f"/jobs/{j['id']}", json={"starts_at": "2026-12-11T09:00:00+03:30"}, headers=auth).json()
    assert datetime.fromisoformat(r["ends_at"]) - datetime.fromisoformat(r["starts_at"]) == timedelta(minutes=90)
    assert r["version"] == 2


def test_patch_rejects_inverted_range_and_status_field(client, auth, customer, service):
    j = make_job(client, auth, customer, service).json()
    r = client.patch(f"/jobs/{j['id']}", json={"ends_at": "2026-12-10T01:00:00+03:30"}, headers=auth)
    assert r.status_code == 422
    client.patch(f"/jobs/{j['id']}", json={"status": "completed"}, headers=auth)  # ignored: not patchable
    assert client.get(f"/jobs/{j['id']}", headers=auth).json()["status"] == "scheduled"


def test_patch_notes_and_references(client, auth, customer, service):
    j = make_job(client, auth, customer, service).json()
    r = client.patch(f"/jobs/{j['id']}", json={"notes": "Gate code 1234", "location": "12 Elm St"}, headers=auth)
    assert r.json()["notes"] == "Gate code 1234"
    assert client.patch(f"/jobs/{j['id']}", json={"customer_id": "nope"}, headers=auth).status_code == 404


def test_list_filters(client, auth, customer, service):
    ids = []
    for day in (10, 11, 12):
        ids.append(make_job(client, auth, customer, service, starts_at=f"2026-12-{day}T09:00:00+00:00").json()["id"])
    client.post(f"/jobs/{ids[0]}/status", json={"status": "cancelled"}, headers=auth)
    assert client.get("/jobs", headers=auth).json()["total"] == 3
    assert client.get("/jobs?status=cancelled", headers=auth).json()["total"] == 1
    assert client.get("/jobs?status=scheduled", headers=auth).json()["total"] == 2
    r = client.get("/jobs", params={"starts_from": "2026-12-11T00:00:00+00:00", "starts_to": "2026-12-12T00:00:00+00:00"}, headers=auth)
    assert [j["id"] for j in r.json()["items"]] == [ids[1]]
    assert client.get(f"/jobs?customer_id={customer['id']}", headers=auth).json()["total"] == 3
    assert client.get("/jobs?customer_id=other", headers=auth).json()["total"] == 0
    assert client.get("/jobs?status=bogus", headers=auth).status_code == 422


def test_list_sorted_by_start(client, auth, customer, service):
    for day in (12, 10, 11):
        make_job(client, auth, customer, service, starts_at=f"2026-12-{day}T09:00:00+00:00")
    starts = [j["starts_at"] for j in client.get("/jobs", headers=auth).json()["items"]]
    assert starts == sorted(starts)


def test_soft_delete_and_tenant_isolation(client, auth, other_auth, customer, service):
    jid = make_job(client, auth, customer, service).json()["id"]
    assert client.get(f"/jobs/{jid}", headers=other_auth).status_code == 404
    assert client.post(f"/jobs/{jid}/status", json={"status": "en_route"}, headers=other_auth).status_code == 404
    assert client.delete(f"/jobs/{jid}", headers=other_auth).status_code == 404
    assert client.delete(f"/jobs/{jid}", headers=auth).status_code == 204
    assert client.get(f"/jobs/{jid}", headers=auth).status_code == 404
    assert client.get("/jobs", headers=auth).json()["total"] == 0
