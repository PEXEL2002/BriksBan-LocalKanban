import os
import uuid

import httpx
import pytest

c = httpx.Client(base_url=os.environ.get("API_URL", "http://localhost:8000"), timeout=10)


def mk(**kw):
    d = dict(id=str(uuid.uuid4()), title="Zadanie", status="plan", priority="p3",
             updated_at="2026-12-08T10:00:00.000Z", base_version=0)
    return d | kw


def mkc(**kw):
    d = dict(id=str(uuid.uuid4()), name="Kat", icon="code", updated_at="2026-12-08T10:00:00.000Z", base_version=0)
    return d | kw


def sync(changes=(), since=0, cats=()):
    epoch = c.get("/health").json()["db_epoch"]  # since > 0 without an epoch means full_resync
    r = c.post("/sync", json={"since": since, "db_epoch": epoch, "changes": list(changes), "category_changes": list(cats)})
    assert r.status_code == 200
    return r.json()


def test_health():
    j = c.get("/health").json()
    assert (j["status"], j["db"]) == ("ok", True) and j["db_epoch"]


def test_crud():
    t = mk(title="  Cegła  ", due_date="2026-12-24")
    r = c.post("/tasks", json=t)
    assert r.status_code == 201
    j = r.json()
    assert (j["title"], j["version"], j["description"], j["is_deleted"]) == ("Cegła", 1, "", False)
    assert j["updated_at"] == "2026-12-08T10:00:00.000Z" and j["due_date"] == "2026-12-24"
    assert c.post("/tasks", json=t).status_code == 409
    assert c.get(f"/tasks/{t['id']}").json()["id"] == t["id"]
    r = c.put(f"/tasks/{t['id']}", json=t | {"status": "done", "base_version": 1})
    assert r.status_code == 200 and r.json()["version"] == 2 and r.json()["status"] == "done"
    assert t["id"] in [x["id"] for x in c.get("/tasks").json()]
    r = c.delete(f"/tasks/{t['id']}", params={"base_version": 2})
    assert r.status_code == 200 and r.json()["is_deleted"] and r.json()["version"] == 3
    assert t["id"] not in [x["id"] for x in c.get("/tasks").json()]
    assert t["id"] in [x["id"] for x in c.get("/tasks", params={"include_deleted": True}).json()]
    assert c.get(f"/tasks/{uuid.uuid4()}").status_code == 404
    assert c.put(f"/tasks/{uuid.uuid4()}", json=mk()).status_code == 404
    assert c.delete(f"/tasks/{uuid.uuid4()}", params={"base_version": 1}).status_code == 404


def test_put_delete_409():
    t = mk()
    c.post("/tasks", json=t)
    r = c.put(f"/tasks/{t['id']}", json=t | {"base_version": 5})
    assert r.status_code == 409
    assert r.json()["detail"] == "version_conflict" and r.json()["server_task"]["version"] == 1
    assert c.delete(f"/tasks/{t['id']}", params={"base_version": 0}).status_code == 409


@pytest.mark.parametrize("bad", [{"title": "   "}, {"title": "x" * 201}, {"status": "nope"}, {"priority": "urgent"}])
def test_validation(bad):
    assert c.post("/tasks", json=mk(**bad)).status_code == 422


def test_sync_push_pull_cursor():
    a, b = mk(), mk(base_version=7)  # base_version > 0 on unknown id still inserts
    r = sync([a, b])
    assert sorted(x["version"] for x in r["applied"]) == [1, 1] and r["conflicts"] == []
    cur = r["cursor"]
    assert {a["id"], b["id"]} <= {x["id"] for x in r["changes"]}
    assert cur >= max(1, len(r["changes"]))
    r2 = sync(since=cur)
    assert r2["changes"] == [] and r2["cursor"] == cur
    r3 = sync([a | {"title": "Nowy", "base_version": 1, "updated_at": "2026-12-08T11:00:00.000Z"}], since=cur)
    assert r3["applied"] == [{"id": a["id"], "version": 2}]
    assert [x["title"] for x in r3["changes"]] == ["Nowy"] and r3["cursor"] > cur


def test_conflict_client_won():
    t = mk()
    sync([t])
    sync([t | {"title": "serwer", "base_version": 1, "updated_at": "2026-12-08T10:05:00.000Z"}])
    r = sync([t | {"title": "klient", "base_version": 1, "updated_at": "2026-12-08T10:06:00.000Z"}])
    assert [x["resolution"] for x in r["conflicts"]] == ["client_won"]
    assert r["applied"] == [{"id": t["id"], "version": 3}]
    assert c.get(f"/tasks/{t['id']}").json()["title"] == "klient"


@pytest.mark.parametrize("ts", ["2026-12-08T10:04:00.000Z", "2026-12-08T10:05:00.000Z"])  # older, tie
def test_conflict_server_won(ts):
    t = mk()
    sync([t])
    sync([t | {"title": "serwer", "base_version": 1, "updated_at": "2026-12-08T10:05:00.000Z"}])
    r = sync([t | {"title": "klient", "base_version": 1, "updated_at": ts}])
    assert r["applied"] == []
    assert [x["resolution"] for x in r["conflicts"]] == ["server_won"]
    assert r["conflicts"][0]["server_task"]["title"] == "serwer"
    assert c.get(f"/tasks/{t['id']}").json()["version"] == 2


def test_sync_delete():
    t = mk()
    cur = sync([t])["cursor"]
    r = sync([t | {"is_deleted": True, "base_version": 1, "updated_at": "2026-12-08T10:10:00.000Z"}], since=cur)
    assert r["applied"] == [{"id": t["id"], "version": 2}]
    assert [(x["id"], x["is_deleted"]) for x in r["changes"]] == [(t["id"], True)]
    # newer edit after delete restores the task
    r = sync([t | {"base_version": 1, "updated_at": "2026-12-08T10:20:00.000Z"}])
    assert [x["resolution"] for x in r["conflicts"]] == ["client_won"]
    assert c.get(f"/tasks/{t['id']}").json()["is_deleted"] is False


