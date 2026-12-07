def test_crud_cycle(client, auth):
    r = client.post("/customers", json={"name": "Ali", "email": "ali@x.example.com"}, headers=auth)
    assert r.status_code == 201
    c = r.json()
    assert c["version"] == 1 and c["id"]
    assert client.get(f"/customers/{c['id']}", headers=auth).json()["name"] == "Ali"
    r = client.patch(f"/customers/{c['id']}", json={"phone": "123"}, headers=auth)
    assert r.json()["phone"] == "123" and r.json()["version"] == 2 and r.json()["name"] == "Ali"
    assert client.delete(f"/customers/{c['id']}", headers=auth).status_code == 204
    assert client.get(f"/customers/{c['id']}", headers=auth).status_code == 404
    assert client.get("/customers", headers=auth).json()["total"] == 0


def test_patch_can_clear_nullable_field(client, auth, customer):
    r = client.patch(f"/customers/{customer['id']}", json={"phone": None}, headers=auth)
    assert r.json()["phone"] is None


def test_validation(client, auth):
    assert client.post("/customers", json={"name": ""}, headers=auth).status_code == 422
    assert client.post("/customers", json={"name": "x", "email": "bad"}, headers=auth).status_code == 422
    assert client.post("/customers", json={}, headers=auth).status_code == 422


def test_pagination(client, auth):
    for i in range(25):
        client.post("/customers", json={"name": f"Cust {i:02d}"}, headers=auth)
    p1 = client.get("/customers?page_size=10", headers=auth).json()
    assert (p1["total"], p1["pages"], p1["page"], len(p1["items"])) == (25, 3, 1, 10)
    p3 = client.get("/customers?page_size=10&page=3", headers=auth).json()
    assert len(p3["items"]) == 5
    names = [c["name"] for pg in (1, 2, 3) for c in client.get(f"/customers?page_size=10&page={pg}", headers=auth).json()["items"]]
    assert names == sorted(names) and len(set(names)) == 25
    assert client.get("/customers?page=99&page_size=10", headers=auth).json()["items"] == []


def test_pagination_bounds(client, auth):
    assert client.get("/customers?page=0", headers=auth).status_code == 422
    assert client.get("/customers?page_size=0", headers=auth).status_code == 422
    assert client.get("/customers?page_size=1000", headers=auth).json()["page_size"] == 100
    empty = client.get("/customers", headers=auth).json()
    assert empty["pages"] == 0 and empty["page_size"] == 20


def test_search(client, auth):
    client.post("/customers", json={"name": "Maryam Karimi", "phone": "0912"}, headers=auth)
    client.post("/customers", json={"name": "Bob", "email": "bob@mary.example.com"}, headers=auth)
    client.post("/customers", json={"name": "Zed"}, headers=auth)
    assert client.get("/customers?q=mar", headers=auth).json()["total"] == 2
    assert client.get("/customers?q=0912", headers=auth).json()["total"] == 1
    assert client.get("/customers?q=nomatch", headers=auth).json()["total"] == 0


def test_tenant_isolation(client, auth, other_auth, customer):
    cid = customer["id"]
    assert client.get(f"/customers/{cid}", headers=other_auth).status_code == 404
    assert client.patch(f"/customers/{cid}", json={"name": "Hax"}, headers=other_auth).status_code == 404
    assert client.delete(f"/customers/{cid}", headers=other_auth).status_code == 404
    assert client.get("/customers", headers=other_auth).json()["total"] == 0
    assert client.get(f"/customers/{cid}", headers=auth).json()["name"] == "Dana Rivers"


def test_unknown_id_404(client, auth):
    assert client.get("/customers/does-not-exist", headers=auth).status_code == 404
