"""Aplikacja FastAPI: start serwera (schemat, migracja priorytetów, seed), CRUD zadań i kategorii oraz /sync."""
import uuid
from contextlib import asynccontextmanager
from datetime import datetime, timezone

from fastapi import Depends, FastAPI, HTTPException
from fastapi.responses import JSONResponse
from sqlalchemy import func, select, text

from .db import SessionLocal, engine, get_db, lock
from .models import PRIORITY_CHECK, Base, Category, ServerMeta, Task, task_seq
from .schemas import (Applied, CategoryChange, CategoryConflict, CategoryOut, Conflict, SyncRequest, SyncResponse,
                      TaskChange, TaskOut)
from .sync import CATEGORY_FIELDS, TASK_FIELDS, apply_change


@asynccontextmanager
async def lifespan(_):
    """Przy starcie tworzy schemat, migruje priorytety, dosiewa kategorie i epokę bazy."""
    # shortcut: brak migracji, zmiana schematu = docker compose down -v; Alembic, gdy pojawią się dane do zachowania.
    Base.metadata.create_all(engine)
    with SessionLocal() as db:
        lock(db)
        # Idempotentna migracja low/medium/high -> p4/p3/p1; nowa wersja i seq, żeby klienci ją pobrali.
        db.execute(text("ALTER TABLE tasks DROP CONSTRAINT IF EXISTS ck_priority"))
        db.execute(text("UPDATE tasks SET priority = CASE priority WHEN 'high' THEN 'p1' WHEN 'medium' THEN 'p3' "
                        "ELSE 'p4' END, version = version + 1, seq = nextval('task_seq') "
                        "WHERE priority IN ('low', 'medium', 'high')"))
        # Priorytet p5 usunięto ze skali: p5 -> p4.
        db.execute(text("UPDATE tasks SET priority = 'p4', version = version + 1, seq = nextval('task_seq') "
                        "WHERE priority = 'p5'"))
        db.execute(text(f"ALTER TABLE tasks ADD CONSTRAINT ck_priority CHECK ({PRIORITY_CHECK})"))
        for i, (name, icon) in enumerate([("Dom", "home"), ("Praca", "work"), ("Zakupy", "shopping")], 1):
            cid = uuid.UUID(f"00000000-0000-4000-8000-{i:012d}")
            if db.get(Category, cid) is None:  # tombstone też liczy się jako obecny, więc usunięte kategorie startowe zostają usunięte
                db.add(Category(id=cid, name=name, icon=icon, color=None, version=1,
                                seq=db.scalar(select(task_seq.next_value())),
                                updated_at=datetime(2026, 1, 1, tzinfo=timezone.utc)))
        if db.get(ServerMeta, "db_epoch") is None:
            db.add(ServerMeta(key="db_epoch", value=str(uuid.uuid4())))
        db.commit()
    yield


app = FastAPI(title="BriksBan", lifespan=lifespan)


@app.get("/health")
def health(db=Depends(get_db)):
    """Sprawdza połączenie z bazą i zwraca db_epoch; 503, gdy baza nie odpowiada."""
    try:
        db.execute(text("SELECT 1"))
    except Exception:
        return JSONResponse({"status": "error", "db": False}, status_code=503)
    return {"status": "ok", "db": True, "db_epoch": db.get(ServerMeta, "db_epoch").value}


@app.get("/tasks", response_model=list[TaskOut])
def list_tasks(include_deleted: bool = False, db=Depends(get_db)):
    """Zwraca zadania posortowane po seq; tombstony tylko z include_deleted."""
    q = select(Task).order_by(Task.seq)
    if not include_deleted:
        q = q.where(Task.is_deleted.is_(False))
    return db.scalars(q).all()


@app.get("/tasks/{id}", response_model=TaskOut)
def get_task(id: uuid.UUID, db=Depends(get_db)):
    """Zwraca zadanie o danym id; 404, gdy nie istnieje."""
    t = db.get(Task, id)
    if t is None:
        raise HTTPException(404, "not_found")
    return t


def _conflict(row, out=TaskOut, key="server_task"):
    """Buduje odpowiedź 409 version_conflict z aktualnym stanem serwera.

    Args:
        row: wiersz ORM ze stanu serwera.
        out: schemat Pydantic do serializacji wiersza.
        key: nazwa pola w JSON, w którym trafia wiersz.

    Returns:
        JSONResponse: odpowiedź ze statusem 409.
    """
    return JSONResponse({"detail": "version_conflict", key: out.model_validate(row).model_dump(mode="json")},
                        status_code=409)


@app.post("/tasks", response_model=TaskOut, status_code=201)
def create_task(ch: TaskChange, db=Depends(get_db)):
    """Tworzy zadanie; 409 already_exists, gdy id jest zajęte."""
    lock(db)
    if db.get(Task, ch.id):
        raise HTTPException(409, "already_exists")
    t, _, _ = apply_change(db, Task, ch, TASK_FIELDS)
    db.commit()
    return t


@app.put("/tasks/{id}", response_model=TaskOut)
def put_task(id: uuid.UUID, ch: TaskChange, db=Depends(get_db)):
    """Aktualizuje zadanie; 404 gdy brak, 409 version_conflict przy innej base_version."""
    lock(db)
    t = db.get(Task, id)
    if t is None:
        raise HTTPException(404, "not_found")
    if ch.base_version != t.version:
        return _conflict(t)
    t, _, _ = apply_change(db, Task, ch.model_copy(update={"id": id}), TASK_FIELDS)
    db.commit()
    return t


@app.delete("/tasks/{id}", response_model=TaskOut)
def delete_task(id: uuid.UUID, base_version: int, db=Depends(get_db)):
    """Oznacza zadanie jako usunięte (tombstone); 404 gdy brak, 409 przy innej base_version."""
    lock(db)
    t = db.get(Task, id)
    if t is None:
        raise HTTPException(404, "not_found")
    if base_version != t.version:
        return _conflict(t)
    ch = TaskChange.model_validate(t, from_attributes=True).model_copy(
        update={"updated_at": datetime.now(timezone.utc), "is_deleted": True, "base_version": base_version})
    t, _, _ = apply_change(db, Task, ch, TASK_FIELDS)
    db.commit()
    return t


@app.get("/categories", response_model=list[CategoryOut])
def list_categories(include_deleted: bool = False, db=Depends(get_db)):
    """Zwraca kategorie posortowane po seq; tombstony tylko z include_deleted."""
    q = select(Category).order_by(Category.seq)
    if not include_deleted:
        q = q.where(Category.is_deleted.is_(False))
    return db.scalars(q).all()


@app.get("/categories/{id}", response_model=CategoryOut)
def get_category(id: uuid.UUID, db=Depends(get_db)):
    """Zwraca kategorię o danym id; 404, gdy nie istnieje."""
    c = db.get(Category, id)
    if c is None:
        raise HTTPException(404, "not_found")
    return c


@app.post("/categories", response_model=CategoryOut, status_code=201)
def create_category(ch: CategoryChange, db=Depends(get_db)):
    """Tworzy kategorię; 409 already_exists, gdy id jest zajęte."""
    lock(db)
    if db.get(Category, ch.id):
        raise HTTPException(409, "already_exists")
    c, _, _ = apply_change(db, Category, ch, CATEGORY_FIELDS)
    db.commit()
    return c


@app.put("/categories/{id}", response_model=CategoryOut)
def put_category(id: uuid.UUID, ch: CategoryChange, db=Depends(get_db)):
    """Aktualizuje kategorię; 404 gdy brak, 409 version_conflict przy innej base_version."""
    lock(db)
    c = db.get(Category, id)
    if c is None:
        raise HTTPException(404, "not_found")
    if ch.base_version != c.version:
        return _conflict(c, CategoryOut, "server_category")
    c, _, _ = apply_change(db, Category, ch.model_copy(update={"id": id}), CATEGORY_FIELDS)
    db.commit()
    return c


@app.delete("/categories/{id}", response_model=CategoryOut)
def delete_category(id: uuid.UUID, base_version: int, db=Depends(get_db)):
    """Usuwa kategorię (tombstone) i zeruje category_id jej zadań; 404 gdy brak, 409 przy innej base_version."""
    lock(db)
    c = db.get(Category, id)
    if c is None:
        raise HTTPException(404, "not_found")
    if base_version != c.version:
        return _conflict(c, CategoryOut, "server_category")
    now = datetime.now(timezone.utc)
    ch = CategoryChange.model_validate(c, from_attributes=True).model_copy(
        update={"updated_at": now, "is_deleted": True, "base_version": base_version})
    c, _, _ = apply_change(db, Category, ch, CATEGORY_FIELDS)
    for t in db.scalars(select(Task).where(Task.category_id == id)):
        t.category_id, t.updated_at, t.version = None, now, t.version + 1
        t.seq = db.scalar(select(task_seq.next_value()))
    db.commit()
    return c


@app.post("/sync", response_model=SyncResponse)
def sync(req: SyncRequest, db=Depends(get_db)):
    """Synchronizacja: stosuje zmiany klienta i zwraca zmiany serwera od kursora.

    Pełny resync (full_resync) następuje przy innym db_epoch, since > 0 bez db_epoch albo since powyżej
    maksymalnego seq; wtedy since liczy się jako 0.
    """
    lock(db)
    epoch = db.get(ServerMeta, "db_epoch").value
    max_seq = max(db.scalar(select(func.max(m.seq))) or 0 for m in (Category, Task))  # liczone przed zastosowaniem zmian klienta
    full = (req.db_epoch is not None and req.db_epoch != epoch) or (req.db_epoch is None and req.since > 0) \
        or req.since > max_seq
    since = 0 if full else req.since
    out = {}
    for pre, model, fields, items, schema, key, conf in (
            ("category_", Category, CATEGORY_FIELDS, req.category_changes, CategoryOut, "server_category", CategoryConflict),
            ("", Task, TASK_FIELDS, req.changes, TaskOut, "server_task", Conflict)):  # najpierw kategorie: klucz obcy zadań
        applied, conflicts = [], []
        for ch in items:
            row, ok, res = apply_change(db, model, ch, fields)
            if ok:
                applied.append(Applied(id=row.id, version=row.version))
            if res:
                conflicts.append(conf(id=row.id, resolution=res, **{key: schema.model_validate(row)}))
        db.flush()
        out[pre + "applied"], out[pre + "conflicts"] = applied, conflicts
        out[pre + "changes"] = [schema.model_validate(r) for r in
                                db.scalars(select(model).where(model.seq > since).order_by(model.seq))]
    out["cursor"] = max(db.scalar(select(func.max(m.seq))) or 0 for m in (Category, Task))
    out["db_epoch"], out["full_resync"] = epoch, full
    db.commit()
    return SyncResponse(**out)
