"""Logika rozstrzygania zmian (wersje, konflikty, auto-purge) wspólna dla kategorii i zadań."""
from datetime import timedelta

from sqlalchemy import select

from .models import Category, Task, task_seq

# Pola kopiowane ze zmiany klienta do wiersza (bez id, version, seq).
CATEGORY_FIELDS = ("name", "icon", "color", "updated_at", "is_deleted")
TASK_FIELDS = ("title", "description", "status", "priority", "due_date", "category_id", "progress",
               "updated_at", "is_deleted")


def apply_change(db, model, ch, fields):
    """Stosuje zmianę klienta do wiersza, dla obu tabel.

    Nowy id tworzy wiersz (version 1). Przy innej base_version wygrywa nowszy updated_at; remis lub starsza
    zmiana oznacza server_won. Zastosowana zmiana podnosi version i nadaje nowy seq. Nie robi commitu.

    Args:
        db: sesja SQLAlchemy.
        model: Category lub Task.
        ch: zmiana klienta (CategoryChange lub TaskChange).
        fields: nazwy pól kopiowanych do wiersza.

    Returns:
        Krotka (wiersz, zastosowano, rozstrzygnięcie); rozstrzygnięcie to "client_won", "server_won"
        albo None, gdy nie było konfliktu.
    """
    if model is Task and ch.category_id and db.get(Category, ch.category_id) is None:
        ch = ch.model_copy(update={"category_id": None})  # nieznana kategoria (np. po wyczyszczeniu serwera) dałaby 500 na kluczu obcym
    row = db.get(model, ch.id)
    seq = db.scalar(select(task_seq.next_value()))
    if row is None:
        row = model(id=ch.id, version=1, seq=seq, **ch.model_dump(include=set(fields)))
        db.add(row)
        return row, True, None
    resolution = None
    if getattr(ch, "auto_purge", False):
        # purge nie nadpisuje zadania otwartego ponownie lub nowszego; poza tym stosuje się bez konfliktu
        if row.status != "done" or row.is_deleted or row.updated_at > ch.updated_at - timedelta(hours=72):
            return row, False, "server_won"
    elif ch.base_version != row.version:
        if ch.updated_at > row.updated_at:
            resolution = "client_won"
        else:
            return row, False, "server_won"
    for f in fields:
        setattr(row, f, getattr(ch, f))
    row.version += 1
    row.seq = seq
    return row, True, resolution
