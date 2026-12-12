"""Połączenie z PostgreSQL: engine, fabryka sesji i blokada zapisów.

Raises:
    RuntimeError: przy imporcie, gdy zmienna środowiskowa DATABASE_URL nie jest ustawiona.
"""
import os

from sqlalchemy import create_engine, text
from sqlalchemy.orm import sessionmaker

DATABASE_URL = os.environ.get("DATABASE_URL")
if not DATABASE_URL:
    raise RuntimeError("DATABASE_URL is not set (brak DATABASE_URL); in Docker it is built from POSTGRES_* in .env")
engine = create_engine(DATABASE_URL, pool_pre_ping=True)
SessionLocal = sessionmaker(engine, expire_on_commit=False)


def get_db():
    """Zależność FastAPI: daje sesję bazy na czas żądania.

    Yields:
        Session: sesja SQLAlchemy, zamykana po zakończeniu żądania.
    """
    with SessionLocal() as db:
        yield db


def lock(db):
    """Zakłada transakcyjny advisory lock, który szereguje wszystkie zapisy.

    Dzięki temu kolejność task_seq jest równa kolejności commitów i kursor synchronizacji nie pomija wierszy.

    Args:
        db: sesja SQLAlchemy; blokada zwalnia się z końcem jej transakcji.
    """
    db.execute(text("SELECT pg_advisory_xact_lock(1)"))
