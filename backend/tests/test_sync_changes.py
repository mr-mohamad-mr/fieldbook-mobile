from conftest import make_job, pull


def test_requires_auth(client):
    assert client.get("/sync/changes").status_code == 401
    assert client.post("/sync/push", json={"mutations": []}).status_code == 401


def test_empty_feed(client, auth):
    body = pull(client, auth)
    assert body["changes"] == [] and body["cursor"] == 0 and body["has_more"] is False


def test_full_sync_returns_everything_in_seq_order(client, auth, customer, service):
    make_job(client, auth, customer, service)
    body = pull(client, auth)
    assert [c["entity"] for c in body["changes"]] == ["customer", "service", "job"]
    assert [c["seq"] for c in body["changes"]] == [1, 2, 3]
    assert body["cursor"] == 3
    assert body["changes"][2]["data"]["customer_id"] == customer["id"]


def test_since_returns_only_newer_changes(client, auth, customer, service):
    cursor = pull(client, auth)["cursor"]
    make_job(client, auth, customer, service)
    body = pull(client, auth, since=cursor)
    assert [c["entity"] for c in body["changes"]] == ["job"]


def test_pull_with_current_cursor_is_empty_and_stable(client, auth, customer):
    cursor = pull(client, auth)["cursor"]
    body = pull(client, auth, since=cursor)
    assert body["changes"] == [] and body["cursor"] == cursor


def test_paging_with_limit_walks_every_change_exactly_once(client, auth, customer, service):
    for i in range(5):
        client.post("/customers", json={"name": f"n{i}"}, headers=auth)
    seen, cursor, pages = [], 0, 0
    while True:
        body = pull(client, auth, since=cursor, limit=3)
        seen += [c["id"] for c in body["changes"]]
        cursor, pages = body["cursor"], pages + 1
        if not body["has_more"]:
            break
    assert len(seen) == 7 and len(set(seen)) == 7 and pages == 3


def test_has_more_false_when_page_is_exactly_full(client, auth, customer, service):
    body = pull(client, auth, limit=2)
    assert len(body["changes"]) == 2 and body["has_more"] is False


def test_updated_row_reappears_with_new_version(client, auth, customer):
    cursor = pull(client, auth)["cursor"]
    client.patch(f"/customers/{customer['id']}", json={"name": "Renamed"}, headers=auth)
    body = pull(client, auth, since=cursor)
    assert body["changes"][0]["version"] == 2 and body["changes"][0]["data"]["name"] == "Renamed"


def test_tombstone_after_delete(client, auth, customer):
    cursor = pull(client, auth)["cursor"]
    client.delete(f"/customers/{customer['id']}", headers=auth)
    rec = pull(client, auth, since=cursor)["changes"][0]
    assert rec["id"] == customer["id"] and rec["data"] is None and rec["deleted_at"]


def test_feed_is_tenant_isolated(client, auth, other_auth, customer):
    assert pull(client, other_auth)["changes"] == []


def test_cursor_ahead_of_server_is_409(client, auth, customer):
    r = client.get("/sync/changes", params={"since": 999}, headers=auth)
    assert r.status_code == 409 and r.json()["detail"]["code"] == "cursor_ahead"


def test_limit_bounds_validated(client, auth):
    assert client.get("/sync/changes", params={"limit": 0}, headers=auth).status_code == 422
    assert client.get("/sync/changes", params={"limit": 1001}, headers=auth).status_code == 422
    assert client.get("/sync/changes", params={"since": -1}, headers=auth).status_code == 422


def test_job_status_change_shows_in_feed(client, auth, customer, service):
    job = make_job(client, auth, customer, service)
    cursor = pull(client, auth)["cursor"]
    client.post(f"/jobs/{job['id']}/status", json={"status": "en_route"}, headers=auth)
    rec = pull(client, auth, since=cursor)["changes"][0]
    assert rec["data"]["status"] == "en_route" and rec["version"] == 2
