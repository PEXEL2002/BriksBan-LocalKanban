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


