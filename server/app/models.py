"""Modele ORM (SQLAlchemy): kategorie, zadania, metadane serwera i sekwencja wersji."""
import uuid
from datetime import date, datetime

from sqlalchemy import BigInteger, Boolean, CheckConstraint, Date, DateTime, ForeignKey, Integer, Sequence, SmallInteger, String, Text
from sqlalchemy.orm import DeclarativeBase, Mapped, mapped_column

PRIORITY_CHECK = "priority IN ('p0','p1','p2','p3','p4')"


class Base(DeclarativeBase):
    """Wspólna baza deklaratywna modeli."""

    pass


# Wspólna sekwencja seq dla kategorii i zadań: podstawa kursora synchronizacji.
task_seq = Sequence("task_seq", metadata=Base.metadata)


class ServerMeta(Base):
    """Pary klucz-wartość z metadanymi serwera (np. db_epoch)."""

    __tablename__ = "server_meta"
    key: Mapped[str] = mapped_column(Text, primary_key=True)
    value: Mapped[str] = mapped_column(Text)


class Category(Base):
    """Kategoria zadań; usunięta zostaje jako tombstone (is_deleted)."""

    __tablename__ = "categories"
    __table_args__ = (
        CheckConstraint("icon IN ('work','home','shopping','study','mail','health','finance','sport','code','other')",
                        name="ck_icon"),
    )
    id: Mapped[uuid.UUID] = mapped_column(primary_key=True)
    name: Mapped[str] = mapped_column(String(40))
    icon: Mapped[str] = mapped_column(String(16))
    color: Mapped[str | None] = mapped_column(String(7))
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    is_deleted: Mapped[bool] = mapped_column(Boolean, default=False, server_default="false")
    version: Mapped[int] = mapped_column(Integer)
    seq: Mapped[int] = mapped_column(BigInteger, index=True)


class Task(Base):
    """Zadanie; usunięte zostaje jako tombstone (is_deleted)."""

    __tablename__ = "tasks"
    __table_args__ = (
        CheckConstraint("status IN ('plan','in_progress','done')", name="ck_status"),
        CheckConstraint(PRIORITY_CHECK, name="ck_priority"),
        CheckConstraint("progress BETWEEN 0 AND 100", name="ck_progress"),
        CheckConstraint("status <> 'done' OR progress IS NULL OR progress = 100", name="ck_progress_done"),
    )
    id: Mapped[uuid.UUID] = mapped_column(primary_key=True)
    title: Mapped[str] = mapped_column(String(200))
    description: Mapped[str] = mapped_column(Text, default="", server_default="")
    status: Mapped[str] = mapped_column(String(16))
    priority: Mapped[str] = mapped_column(String(8))
    due_date: Mapped[date | None] = mapped_column(Date)
    category_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("categories.id"), index=True)
    progress: Mapped[int | None] = mapped_column(SmallInteger)
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    is_deleted: Mapped[bool] = mapped_column(Boolean, default=False, server_default="false")
    version: Mapped[int] = mapped_column(Integer)
    seq: Mapped[int] = mapped_column(BigInteger, index=True)
