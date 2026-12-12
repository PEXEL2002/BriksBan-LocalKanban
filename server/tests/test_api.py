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


SEED = {"00000000-0000-4000-8000-00000000000" + n: name for n, name in (("1", "Dom"), ("2", "Praca"), ("3", "Zakupy"))}


def test_seed_categories():
    got = [x for x in c.get("/categories", params={"include_deleted": True}).json() if x["id"] in SEED]
    assert sorted(x["id"] for x in got) == sorted(SEED)  # każda dokładnie raz
    # użytkownik mógł edytować kategorie startowe na serwerze deweloperskim; nietknięte (v1) muszą być jak w seedzie
    for x in (x for x in got if x["version"] == 1):
        assert (x["name"], x["updated_at"], x["color"]) == (SEED[x["id"]], "2026-01-01T00:00:00.000Z", None)


def test_category_crud():
    k = mkc(name="  Sport  ", color="#FFB020")
    r = c.post("/categories", json=k)
    assert r.status_code == 201
    assert (r.json()["name"], r.json()["version"], r.json()["color"]) == ("Sport", 1, "#FFB020")
    assert c.post("/categories", json=k).status_code == 409
    assert c.get(f"/categories/{k['id']}").json()["id"] == k["id"]
    r = c.put(f"/categories/{k['id']}", json=k | {"color": None, "base_version": 1})
    assert r.status_code == 200 and r.json()["version"] == 2 and r.json()["color"] is None
    r = c.put(f"/categories/{k['id']}", json=k | {"base_version": 1})
    assert r.status_code == 409 and r.json()["server_category"]["version"] == 2
    assert c.delete(f"/categories/{k['id']}", params={"base_version": 1}).status_code == 409
    r = c.delete(f"/categories/{k['id']}", params={"base_version": 2})
    assert r.status_code == 200 and r.json()["is_deleted"] and r.json()["version"] == 3
    assert k["id"] not in [x["id"] for x in c.get("/categories").json()]
    assert k["id"] in [x["id"] for x in c.get("/categories", params={"include_deleted": True}).json()]
    assert c.get(f"/categories/{uuid.uuid4()}").status_code == 404
    assert c.put(f"/categories/{uuid.uuid4()}", json=mkc()).status_code == 404
    assert c.delete(f"/categories/{uuid.uuid4()}", params={"base_version": 1}).status_code == 404


@pytest.mark.parametrize("bad", [{"name": " "}, {"name": "x" * 41}, {"icon": "rocket"}, {"color": "red"}, {"color": "#12345"}])
def test_category_validation(bad):
    assert c.post("/categories", json=mkc(**bad)).status_code == 422


def test_delete_category_clears_tasks():
    k = mkc()
    c.post("/categories", json=k)
    t = mk(category_id=k["id"], progress=30)
    c.post("/tasks", json=t)
    cur = sync()["cursor"]
    c.delete(f"/categories/{k['id']}", params={"base_version": 1})
    j = c.get(f"/tasks/{t['id']}").json()
    assert (j["category_id"], j["version"], j["progress"]) == (None, 2, 30)
    assert j["updated_at"] > t["updated_at"]
    assert t["id"] in [x["id"] for x in sync(since=cur)["changes"]]


def test_sync_category_and_task_same_request():
    k, t = mkc(), mk(category_id=None)
    t["category_id"] = k["id"]
    t["progress"] = 40
    r = sync([t], cats=[k])
    assert r["category_applied"] == [{"id": k["id"], "version": 1}] and r["applied"] == [{"id": t["id"], "version": 1}]
    assert k["id"] in [x["id"] for x in r["category_changes"]]
    got = next(x for x in r["changes"] if x["id"] == t["id"])
    assert (got["category_id"], got["progress"]) == (k["id"], 40)
    assert sync(since=r["cursor"])["cursor"] == r["cursor"]


def test_sync_without_category_changes_field():
    assert c.post("/sync", json={"since": 0}).status_code == 200


@pytest.mark.parametrize("bad", [{"progress": 101}, {"progress": -1}, {"status": "done", "progress": 50}])
def test_progress_validation(bad):
    assert c.post("/tasks", json=mk(**bad)).status_code == 422
    assert c.post("/sync", json={"changes": [mk(**bad)]}).status_code == 422


def test_done_progress_ok():
    assert c.post("/tasks", json=mk(status="done", progress=100)).status_code == 201
    assert c.post("/tasks", json=mk(status="done")).json()["progress"] is None


def test_unknown_category_becomes_null():
    t = mk(category_id=str(uuid.uuid4()))
    assert c.post("/tasks", json=t).json()["category_id"] is None
    t2 = mk(category_id=str(uuid.uuid4()))
    sync([t2])
    assert c.get(f"/tasks/{t2['id']}").json()["category_id"] is None


@pytest.mark.parametrize("ts,res", [("2026-12-08T10:06:00.000Z", "client_won"), ("2026-12-08T10:05:00.000Z", "server_won")])
def test_category_conflict(ts, res):
    k = mkc()
    sync(cats=[k])
    sync(cats=[k | {"name": "serwer", "base_version": 1, "updated_at": "2026-12-08T10:05:00.000Z"}])
    r = sync(cats=[k | {"name": "klient", "base_version": 1, "updated_at": ts}])
    assert [x["resolution"] for x in r["category_conflicts"]] == [res]
    if res == "server_won":
        assert r["category_applied"] == [] and r["category_conflicts"][0]["server_category"]["name"] == "serwer"
    else:
        assert r["category_applied"] == [{"id": k["id"], "version": 3}]
    assert c.get(f"/categories/{k['id']}").json()["name"] == ("klient" if res == "client_won" else "serwer")


def test_priority_scale_p0_p4():
    for p in ["p0", "p1", "p2", "p3", "p4"]:
        r = c.post("/tasks", json=mk(priority=p))
        assert r.status_code == 201, r.text
        assert r.json()["priority"] == p
    assert c.post("/tasks", json=mk(priority="p6")).status_code == 422
    assert c.post("/tasks", json={k: v for k, v in mk().items() if k != "priority"}).json()["priority"] == "p1"


@pytest.mark.parametrize("old,new", [("high", "p1"), ("medium", "p3"), ("low", "p4"), ("p5", "p4")])
def test_legacy_priority_is_mapped(old, new):
    t = mk(priority=old)
    res = sync([t])
    assert [a["id"] for a in res["applied"]] == [t["id"]]
    assert c.get(f"/tasks/{t['id']}").json()["priority"] == new


@pytest.mark.parametrize("bad", [[], {}, 5, None, "x"])
def test_priority_wrong_type_422(bad):
    assert c.post("/tasks", json=mk(priority=bad)).status_code == 422


def _done_task():
    t = mk(status="done", updated_at="2026-12-01T10:00:00.000Z")
    sync([t])
    return t


def _purge(t, ts):
    return sync([t | {"is_deleted": True, "auto_purge": True, "base_version": 1, "updated_at": ts}])


def test_auto_purge_old_done_applied():
    t = _done_task()
    r = _purge(t, "2026-12-05T10:00:00.000Z")
    assert r["applied"] == [{"id": t["id"], "version": 2}] and r["conflicts"] == []
    assert c.get(f"/tasks/{t['id']}").json()["is_deleted"] is True


@pytest.mark.parametrize("reopen,ts", [(True, "2026-12-05T10:00:00.000Z"), (False, "2026-12-03T10:00:00.000Z")])
def test_auto_purge_rejected(reopen, ts):
    t = _done_task()
    if reopen:
        sync([t | {"status": "plan", "base_version": 1, "updated_at": "2026-12-02T10:00:00.000Z"}])
    before = c.get(f"/tasks/{t['id']}").json()
    r = _purge(t, ts)
    assert r["applied"] == [] and [x["resolution"] for x in r["conflicts"]] == ["server_won"]
    assert c.get(f"/tasks/{t['id']}").json() == before and before["is_deleted"] is False


def test_sync_db_epoch_and_full_resync():
    epoch = c.get("/health").json()["db_epoch"]
    t = mk()
    sync([t])
    cursor = sync()["cursor"]
    post = lambda **kw: c.post("/sync", json=kw).json()
    r = post(since=cursor, db_epoch=epoch)
    assert (r["db_epoch"], r["full_resync"], r["changes"]) == (epoch, False, [])
    assert post(since=cursor, db_epoch="foreign")["full_resync"] is True
    r = post(since=cursor + 1000, db_epoch=epoch)
    assert r["full_resync"] is True and t["id"] in [x["id"] for x in r["changes"]]
