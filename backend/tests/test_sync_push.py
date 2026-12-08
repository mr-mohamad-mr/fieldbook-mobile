import uuid
from datetime import datetime, timedelta, timezone

from conftest import T0, iso, make_job, mut, pull, push, push1

# Server rows are stamped with the real clock, so 'later' must be relative to now, not to T0.
LATER = datetime.now(timezone.utc) + timedelta(days=1)
EARLIER = T0 - timedelta(days=30)


def new_customer(client, auth, name="Offline Olive"):
    cid = str(uuid.uuid4())
    res = push1(client, auth, mut("customer", "create", cid, data={"name": name}))
    assert res["status"] == "applied", res
    return cid


def new_service(client, auth):
    sid = str(uuid.uuid4())
    res = push1(client, auth, mut("service", "create", sid, data={"name": "Tune-up", "duration_minutes": 60}))
    assert res["status"] == "applied", res
    return sid


def job_data(cid, sid, start=T0, **extra):
    return {"customer_id": cid, "service_id": sid, "starts_at": iso(start), "ends_at": iso(start + timedelta(hours=1)), **extra}


# ---- create
def test_create_customer_with_client_id(client, auth):
    cid = str(uuid.uuid4())
    res = push1(client, auth, mut("customer", "create", cid, data={"name": "Olive", "phone": "1"}))
    assert res["status"] == "applied" and res["applied"] and res["record"]["id"] == cid
    assert res["record"]["version"] == 1 and res["record"]["data"]["name"] == "Olive"
    assert client.get(f"/customers/{cid}", headers=auth).json()["name"] == "Olive"


def test_create_service_and_job_in_one_batch(client, auth):
    cid, sid, jid = (str(uuid.uuid4()) for _ in range(3))
    out = push(
        client, auth,
        mut("customer", "create", cid, data={"name": "C"}),
        mut("service", "create", sid, data={"name": "S", "duration_minutes": 45}),
        mut("job", "create", jid, data={"customer_id": cid, "service_id": sid, "starts_at": iso(T0)}),
    )
    assert [r["status"] for r in out["results"]] == ["applied"] * 3
    job = out["results"][2]["record"]["data"]
    assert job["status"] == "scheduled"
    assert job["ends_at"].startswith("2026-03-02T09:45")  # defaulted from the service duration
    assert out["cursor"] == 3


def test_create_existing_id_is_rejected_with_current_record(client, auth):
    cid = new_customer(client, auth)
    res = push1(client, auth, mut("customer", "create", cid, data={"name": "Other"}))
    assert res["status"] == "rejected" and res["error"]["code"] == "already_exists"
    assert res["record"]["data"]["name"] == "Offline Olive"


def test_create_cannot_claim_another_tenants_id(client, auth, other_auth):
    cid = new_customer(client, auth)
    res = push1(client, other_auth, mut("customer", "create", cid, data={"name": "Thief"}))
    assert res["error"]["code"] == "id_taken" and res["record"] is None


def test_create_validation_error(client, auth):
    res = push1(client, auth, mut("customer", "create", data={"name": ""}))
    assert res["status"] == "rejected" and res["error"]["code"] == "validation_error"


def test_create_unknown_fields_rejected(client, auth):
    res = push1(client, auth, mut("customer", "create", data={"name": "X", "role": "admin"}))
    assert res["error"]["code"] == "unknown_fields" and "role" in res["error"]["message"]


def test_create_job_with_missing_customer(client, auth):
    sid = new_service(client, auth)
    res = push1(client, auth, mut("job", "create", data=job_data(str(uuid.uuid4()), sid)))
    assert res["error"]["code"] == "reference_not_found"


def test_create_job_with_other_tenants_customer(client, auth, other_auth):
    cid = new_customer(client, other_auth)
    sid = new_service(client, auth)
    res = push1(client, auth, mut("job", "create", data=job_data(cid, sid)))
    assert res["error"]["code"] == "reference_not_found"


def test_create_job_with_deleted_customer(client, auth):
    cid, sid = new_customer(client, auth), new_service(client, auth)
    client.delete(f"/customers/{cid}", headers=auth)
    res = push1(client, auth, mut("job", "create", data=job_data(cid, sid)))
    assert res["error"]["code"] == "reference_not_found"


def test_create_job_cannot_set_status(client, auth):
    cid, sid = new_customer(client, auth), new_service(client, auth)
    res = push1(client, auth, mut("job", "create", data=job_data(cid, sid, status="completed")))
    assert res["error"]["code"] == "unknown_fields"


def test_offline_overlap_is_accepted_but_flagged(client, auth, customer, service):
    existing = make_job(client, auth, customer, service)
    res = push1(client, auth, mut("job", "create", data=job_data(customer["id"], service["id"], T0 + timedelta(minutes=30))))
    assert res["status"] == "applied" and res["overlaps"] == [existing["id"]]


def test_no_overlap_means_empty_overlaps(client, auth, customer, service):
    res = push1(client, auth, mut("job", "create", data=job_data(customer["id"], service["id"])))
    assert res["overlaps"] == []


# ---- idempotency
def test_replayed_push_does_not_duplicate(client, auth):
    m = mut("customer", "create", data={"name": "Once"}, key="idem-key-0001")
    first = push1(client, auth, m)
    second = push1(client, auth, m)
    assert first["replayed"] is False and second["replayed"] is True
    assert second["record"]["id"] == first["record"]["id"] == m["id"]
    assert len(pull(client, auth)["changes"]) == 1


def test_replay_of_rejected_mutation_stays_rejected(client, auth):
    m = mut("customer", "create", data={"name": ""}, key="idem-key-0002")
    assert push1(client, auth, m)["status"] == "rejected"
    again = push1(client, auth, m)
    assert again["status"] == "rejected" and again["replayed"] is True


def test_same_key_with_different_payload_is_refused(client, auth):
    cid = str(uuid.uuid4())
    push1(client, auth, mut("customer", "create", cid, data={"name": "A"}, key="idem-key-0003"))
    res = push1(client, auth, mut("customer", "create", cid, data={"name": "B"}, key="idem-key-0003"))
    assert res["error"]["code"] == "idempotency_key_reused"
    assert client.get(f"/customers/{cid}", headers=auth).json()["name"] == "A"


def test_same_key_twice_in_one_batch_applies_once(client, auth):
    m = mut("customer", "create", data={"name": "Twice"}, key="idem-key-0004")
    out = push(client, auth, m, m)
    assert [r["replayed"] for r in out["results"]] == [False, True]
    assert len(pull(client, auth)["changes"]) == 1


def test_keys_are_scoped_per_business(client, auth, other_auth):
    push1(client, auth, mut("customer", "create", data={"name": "A"}, key="shared-key-01"))
    res = push1(client, other_auth, mut("customer", "create", data={"name": "B"}, key="shared-key-01"))
    assert res["status"] == "applied" and res["replayed"] is False


def test_replayed_update_is_not_reapplied(client, auth):
    cid = new_customer(client, auth)
    m = mut("customer", "update", cid, base=1, data={"name": "Renamed"}, key="idem-key-0005")
    push1(client, auth, m)
    push1(client, auth, m)
    assert client.get(f"/customers/{cid}", headers=auth).json()["version"] == 2


# ---- update and conflicts
def test_clean_update_applies_and_bumps_version(client, auth):
    cid = new_customer(client, auth)
    res = push1(client, auth, mut("customer", "update", cid, base=1, data={"phone": "999"}))
    assert res["status"] == "applied" and res["record"]["version"] == 2 and res["conflict"] is None


def test_update_requires_base_version(client, auth):
    r = client.post("/sync/push", json={"mutations": [mut("customer", "update", data={"name": "x"})]}, headers=auth)
    assert r.status_code == 422


def test_update_missing_row(client, auth):
    res = push1(client, auth, mut("customer", "update", base=1, data={"name": "x"}))
    assert res["error"]["code"] == "not_found"


def test_update_other_tenants_row_looks_missing(client, auth, other_auth):
    cid = new_customer(client, auth)
    res = push1(client, other_auth, mut("customer", "update", cid, base=1, data={"name": "x"}))
    assert res["error"]["code"] == "not_found"
    assert client.get(f"/customers/{cid}", headers=auth).json()["name"] == "Offline Olive"


def test_update_with_empty_data_rejected(client, auth):
    cid = new_customer(client, auth)
    assert push1(client, auth, mut("customer", "update", cid, base=1, data={}))["error"]["code"] == "validation_error"


def test_base_version_ahead_of_server_rejected(client, auth):
    cid = new_customer(client, auth)
    res = push1(client, auth, mut("customer", "update", cid, base=7, data={"name": "x"}))
    assert res["error"]["code"] == "invalid_base_version"


def test_stale_update_newer_client_wins(client, auth):
    cid = new_customer(client, auth)
    client.patch(f"/customers/{cid}", json={"name": "Server edit"}, headers=auth)  # server now v2
    res = push1(client, auth, mut("customer", "update", cid, base=1, data={"name": "Client edit"}, at=LATER))
    assert res["status"] == "conflict" and res["applied"] is True
    assert res["conflict"]["resolution"] == "client_wins" and res["conflict"]["fields"] == ["name"]
    assert res["record"]["data"]["name"] == "Client edit" and res["record"]["version"] == 3


def test_stale_update_older_client_loses(client, auth):
    cid = new_customer(client, auth)
    client.patch(f"/customers/{cid}", json={"name": "Server edit"}, headers=auth)
    res = push1(client, auth, mut("customer", "update", cid, base=1, data={"name": "Client edit"}, at=EARLIER))
    assert res["status"] == "conflict" and res["applied"] is False
    assert res["conflict"]["resolution"] == "server_wins"
    assert res["record"]["data"]["name"] == "Server edit" and res["record"]["version"] == 2


def test_stale_update_without_timestamp_uses_receipt_time(client, auth):
    cid = new_customer(client, auth)
    client.patch(f"/customers/{cid}", json={"name": "Server edit"}, headers=auth)
    res = push1(client, auth, mut("customer", "update", cid, base=1, data={"name": "Client edit"}))
    assert res["conflict"]["resolution"] == "client_wins"


def test_stale_update_only_reports_fields_that_differ(client, auth):
    cid = new_customer(client, auth)
    client.patch(f"/customers/{cid}", json={"phone": "111"}, headers=auth)
    res = push1(client, auth, mut("customer", "update", cid, base=1, data={"name": "Offline Olive", "phone": "222"}, at=LATER))
    assert res["conflict"]["fields"] == ["phone"]


def test_stale_update_that_already_matches_is_a_quiet_noop(client, auth):
    cid = new_customer(client, auth)
    client.patch(f"/customers/{cid}", json={"name": "Same"}, headers=auth)
    res = push1(client, auth, mut("customer", "update", cid, base=1, data={"name": "Same"}, at=LATER))
    assert res["status"] == "applied" and res["applied"] is False and res["conflict"] is None
    assert res["record"]["version"] == 2
    assert client.get("/sync/conflicts", headers=auth).json()["total"] == 0


def test_update_on_server_deleted_row_never_resurrects(client, auth):
    cid = new_customer(client, auth)
    client.delete(f"/customers/{cid}", headers=auth)
    res = push1(client, auth, mut("customer", "update", cid, base=1, data={"name": "Zombie"}, at=LATER))
    assert res["status"] == "conflict" and res["conflict"]["reason"] == "deleted_on_server"
    assert res["record"]["deleted_at"] is not None
    assert client.get(f"/customers/{cid}", headers=auth).status_code == 404


def test_job_move_keeps_duration_and_flags_overlap(client, auth, customer, service):
    a = make_job(client, auth, customer, service)
    b = make_job(client, auth, customer, service, start=T0 + timedelta(hours=5), minutes=30)
    res = push1(client, auth, mut("job", "update", b["id"], base=1, data={"starts_at": iso(T0 + timedelta(minutes=30))}))
    assert res["applied"] and res["overlaps"] == [a["id"]]
    assert res["record"]["data"]["ends_at"].startswith("2026-03-02T10:00")


def test_job_update_invalid_interval(client, auth, customer, service):
    job = make_job(client, auth, customer, service)
    res = push1(client, auth, mut("job", "update", job["id"], base=1, data={"ends_at": iso(T0 - timedelta(hours=1))}))
    assert res["error"]["code"] == "validation_error"


def test_job_update_cannot_change_status_through_update(client, auth, customer, service):
    job = make_job(client, auth, customer, service)
    res = push1(client, auth, mut("job", "update", job["id"], base=1, data={"status": "completed"}))
    assert res["error"]["code"] == "unknown_fields"


def test_job_update_to_foreign_customer_rejected(client, auth, other_auth, customer, service):
    foreign = new_customer(client, other_auth)
    job = make_job(client, auth, customer, service)
    res = push1(client, auth, mut("job", "update", job["id"], base=1, data={"customer_id": foreign}))
    assert res["error"]["code"] == "reference_not_found"


# ---- delete
def test_delete_applies_and_creates_tombstone(client, auth):
    cid = new_customer(client, auth)
    res = push1(client, auth, mut("customer", "delete", cid, base=1))
    assert res["status"] == "applied" and res["record"]["deleted_at"] and res["record"]["data"] is None
    assert client.get(f"/customers/{cid}", headers=auth).status_code == 404


def test_delete_twice_is_a_noop(client, auth):
    cid = new_customer(client, auth)
    push1(client, auth, mut("customer", "delete", cid, base=1))
    res = push1(client, auth, mut("customer", "delete", cid, base=1))
    assert res["status"] == "applied" and res["applied"] is False


def test_delete_missing_row(client, auth):
    assert push1(client, auth, mut("customer", "delete", base=1))["error"]["code"] == "not_found"


def test_stale_delete_newer_than_server_edit_wins(client, auth):
    cid = new_customer(client, auth)
    client.patch(f"/customers/{cid}", json={"name": "Edited"}, headers=auth)
    res = push1(client, auth, mut("customer", "delete", cid, base=1, at=LATER))
    assert res["status"] == "conflict" and res["applied"] and res["conflict"]["resolution"] == "client_wins"
    assert client.get(f"/customers/{cid}", headers=auth).status_code == 404


def test_stale_delete_older_than_server_edit_loses(client, auth):
    cid = new_customer(client, auth)
    client.patch(f"/customers/{cid}", json={"name": "Edited"}, headers=auth)
    res = push1(client, auth, mut("customer", "delete", cid, base=1, at=EARLIER))
    assert res["applied"] is False and res["conflict"]["resolution"] == "server_wins"
    assert client.get(f"/customers/{cid}", headers=auth).status_code == 200


def test_delete_shows_up_in_changes_feed(client, auth):
    cid = new_customer(client, auth)
    cursor = pull(client, auth)["cursor"]
    push1(client, auth, mut("customer", "delete", cid, base=1))
    rec = pull(client, auth, since=cursor)["changes"][0]
    assert rec["id"] == cid and rec["data"] is None


# ---- status
def test_status_transition_applies(client, auth, customer, service):
    job = make_job(client, auth, customer, service)
    res = push1(client, auth, mut("job", "status", job["id"], base=1, data={"status": "en_route"}))
    assert res["status"] == "applied" and res["record"]["data"]["status"] == "en_route"


def test_status_without_base_version_is_allowed(client, auth, customer, service):
    job = make_job(client, auth, customer, service)
    res = push1(client, auth, mut("job", "status", job["id"], data={"status": "en_route"}))
    assert res["status"] == "applied"


def test_illegal_transition_rejected_with_server_record(client, auth, customer, service):
    job = make_job(client, auth, customer, service)
    res = push1(client, auth, mut("job", "status", job["id"], base=1, data={"status": "completed"}))
    assert res["status"] == "rejected" and res["error"]["code"] == "invalid_transition"
    assert res["record"]["data"]["status"] == "scheduled"


def test_status_to_same_value_is_noop(client, auth, customer, service):
    job = make_job(client, auth, customer, service)
    res = push1(client, auth, mut("job", "status", job["id"], base=1, data={"status": "scheduled"}))
    assert res["status"] == "applied" and res["applied"] is False


def test_stale_legal_status_change_applies_and_is_logged(client, auth, customer, service):
    job = make_job(client, auth, customer, service)
    client.patch(f"/jobs/{job['id']}", json={"notes": "edited elsewhere"}, headers=auth)
    res = push1(client, auth, mut("job", "status", job["id"], base=1, data={"status": "en_route"}))
    assert res["status"] == "conflict" and res["applied"] and res["conflict"]["fields"] == ["status"]


def test_stale_illegal_status_change_logs_server_wins(client, auth, customer, service):
    job = make_job(client, auth, customer, service)
    client.post(f"/jobs/{job['id']}/status", json={"status": "cancelled"}, headers=auth)
    res = push1(client, auth, mut("job", "status", job["id"], base=1, data={"status": "en_route"}))
    assert res["error"]["code"] == "invalid_transition"
    log = client.get("/sync/conflicts", headers=auth).json()
    assert log["total"] == 1 and log["items"][0]["reason"] == "invalid_transition"


def test_status_on_deleted_job(client, auth, customer, service):
    job = make_job(client, auth, customer, service)
    client.delete(f"/jobs/{job['id']}", headers=auth)
    res = push1(client, auth, mut("job", "status", job["id"], base=1, data={"status": "en_route"}))
    assert res["status"] == "conflict" and res["conflict"]["reason"] == "deleted_on_server"


def test_status_base_version_ahead_rejected(client, auth, customer, service):
    job = make_job(client, auth, customer, service)
    res = push1(client, auth, mut("job", "status", job["id"], base=9, data={"status": "en_route"}))
    assert res["error"]["code"] == "invalid_base_version"


def test_status_op_only_for_jobs(client, auth):
    r = client.post("/sync/push", json={"mutations": [mut("customer", "status", base=1, data={"status": "x"})]}, headers=auth)
    assert r.status_code == 422


def test_status_invalid_value(client, auth, customer, service):
    job = make_job(client, auth, customer, service)
    res = push1(client, auth, mut("job", "status", job["id"], base=1, data={"status": "teleported"}))
    assert res["error"]["code"] == "validation_error"


def test_full_offline_workday_round_trip(client, auth, customer, service):
    job = make_job(client, auth, customer, service)
    out = push(
        client, auth,
        mut("job", "status", job["id"], base=1, data={"status": "en_route"}),
        mut("job", "status", job["id"], base=2, data={"status": "in_progress"}),
        mut("job", "update", job["id"], base=3, data={"notes": "replaced valve"}),
        mut("job", "status", job["id"], base=4, data={"status": "completed"}),
    )
    assert [r["status"] for r in out["results"]] == ["applied"] * 4
    final = client.get(f"/jobs/{job['id']}", headers=auth).json()
    assert final["status"] == "completed" and final["notes"] == "replaced valve" and final["version"] == 5


# ---- batches and the conflict log
def test_failure_in_one_mutation_does_not_block_the_rest(client, auth):
    out = push(
        client, auth,
        mut("customer", "create", data={"name": "Good 1"}),
        mut("customer", "create", data={"name": ""}),
        mut("customer", "create", data={"name": "Good 2"}),
    )
    assert [r["status"] for r in out["results"]] == ["applied", "rejected", "applied"]
    assert len(pull(client, auth)["changes"]) == 2


def test_batch_limits(client, auth):
    assert client.post("/sync/push", json={"mutations": []}, headers=auth).status_code == 422
    many = [mut("customer", "create", data={"name": "x"}) for _ in range(101)]
    assert client.post("/sync/push", json={"mutations": many}, headers=auth).status_code == 422


def test_short_idempotency_key_rejected(client, auth):
    r = client.post("/sync/push", json={"mutations": [mut("customer", "create", data={"name": "x"}, key="short")]}, headers=auth)
    assert r.status_code == 422


def test_naive_client_timestamp_rejected(client, auth):
    m = mut("customer", "create", data={"name": "x"})
    m["client_updated_at"] = "2026-03-02T09:00:00"
    assert client.post("/sync/push", json={"mutations": [m]}, headers=auth).status_code == 422


def test_push_cursor_matches_feed(client, auth):
    out = push(client, auth, mut("customer", "create", data={"name": "a"}), mut("customer", "create", data={"name": "b"}))
    assert out["cursor"] == pull(client, auth)["cursor"] == 2


def test_conflict_log_records_both_sides(client, auth):
    cid = new_customer(client, auth)
    client.patch(f"/customers/{cid}", json={"name": "Server edit"}, headers=auth)
    push1(client, auth, mut("customer", "update", cid, base=1, data={"name": "Client edit"}, at=EARLIER, key="conflict-key-1"))
    log = client.get("/sync/conflicts", headers=auth).json()
    item = log["items"][0]
    assert item["entity"] == "customer" and item["entity_id"] == cid and item["resolution"] == "server_wins"
    assert item["client_data"] == {"name": "Client edit"} and item["server_data"]["name"] == "Server edit"
    assert item["base_version"] == 1 and item["server_version"] == 2 and item["idempotency_key"] == "conflict-key-1"


def test_conflict_log_filter_and_isolation(client, auth, other_auth):
    a, b = new_customer(client, auth), new_customer(client, auth, "B")
    for cid in (a, b):
        client.patch(f"/customers/{cid}", json={"name": "S"}, headers=auth)
        push1(client, auth, mut("customer", "update", cid, base=1, data={"name": "C"}, at=LATER))
    assert client.get("/sync/conflicts", headers=auth).json()["total"] == 2
    assert client.get("/sync/conflicts", params={"entity_id": a}, headers=auth).json()["total"] == 1
    assert client.get("/sync/conflicts", headers=other_auth).json()["total"] == 0


def test_conflict_log_requires_auth_and_paginates(client, auth):
    assert client.get("/sync/conflicts").status_code == 401
    page = client.get("/sync/conflicts", params={"page_size": 1}, headers=auth).json()
    assert page["pages"] == 0 and page["items"] == []


def test_two_devices_converge(client, auth):
    """Device A and B both edit offline from v1; after syncing, both pull the same final state."""
    cid = new_customer(client, auth)
    a = push1(client, auth, mut("customer", "update", cid, base=1, data={"name": "From A"}, at=T0 + timedelta(minutes=1)))
    b = push1(client, auth, mut("customer", "update", cid, base=1, data={"name": "From B"}, at=T0 + timedelta(minutes=5)))
    assert a["status"] == "applied" and b["status"] == "conflict" and b["applied"] is False
    final = {c["id"]: c for c in pull(client, auth)["changes"]}[cid]
    assert final["data"]["name"] == "From A" and final["version"] == 2
    assert b["record"]["data"]["name"] == "From A"  # B learns the winning state from the response
