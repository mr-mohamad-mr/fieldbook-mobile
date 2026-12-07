def test_crud_cycle(client, auth):
    r = client.post("/services", json={"name": "Install", "duration_minutes": 60, "price_cents": 5000}, headers=auth)
    assert r.status_code == 201
    s = r.json()
    r = client.patch(f"/services/{s['id']}", json={"price_cents": 7500}, headers=auth)
    assert r.json()["price_cents"] == 7500 and r.json()["version"] == 2
    assert client.get(f"/services/{s['id']}", headers=auth).json()["duration_minutes"] == 60
    assert client.delete(f"/services/{s['id']}", headers=auth).status_code == 204
    assert client.get(f"/services/{s['id']}", headers=auth).status_code == 404


def test_validation(client, auth):
    bad = [
        {"name": "x", "duration_minutes": 0},
        {"name": "x", "duration_minutes": -5},
        {"name": "x", "duration_minutes": 24 * 60 + 1},
        {"name": "x", "duration_minutes": 30, "price_cents": -1},
        {"name": "", "duration_minutes": 30},
    ]
    for body in bad:
        assert client.post("/services", json=body, headers=auth).status_code == 422, body


def test_list_sorted_and_paginated(client, auth):
    for n in ("C", "A", "B"):
        client.post("/services", json={"name": n, "duration_minutes": 30}, headers=auth)
    page = client.get("/services?page_size=2", headers=auth).json()
    assert [s["name"] for s in page["items"]] == ["A", "B"] and page["pages"] == 2


def test_tenant_isolation(client, auth, other_auth, service):
    assert client.get(f"/services/{service['id']}", headers=other_auth).status_code == 404
    assert client.get("/services", headers=other_auth).json()["total"] == 0
