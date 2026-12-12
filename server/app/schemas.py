"""Schematy Pydantic: zmiany od klienta, odpowiedzi API i żądanie/odpowiedź /sync."""
import uuid
from datetime import date, datetime, timezone
from typing import Annotated, Literal

from pydantic import AfterValidator, BeforeValidator, BaseModel, ConfigDict, Field, PlainSerializer, StringConstraints, model_validator


def _utc(v: datetime) -> datetime:
    """Zwraca czas w UTC; wartość bez strefy traktuje jako UTC."""
    return v.replace(tzinfo=timezone.utc) if v.tzinfo is None else v.astimezone(timezone.utc)


def _iso(v: datetime) -> str:
    """Formatuje czas jako ISO 8601 UTC z milisekundami, np. 2026-01-01T00:00:00.000Z."""
    return _utc(v).strftime("%Y-%m-%dT%H:%M:%S.") + f"{v.microsecond // 1000:03d}Z"


# Czas zawsze w UTC; w JSON z dokładnością do milisekund.
UtcMs = Annotated[datetime, AfterValidator(_utc), PlainSerializer(_iso, return_type=str)]
Status = Literal["plan", "in_progress", "done"]
# Starsze wartości priorytetu od starszych klientów mapujemy na skalę p0-p4 zamiast zwracać 422.
LEGACY_PRIORITY = {"high": "p1", "medium": "p3", "low": "p4", "p5": "p4"}
Priority = Literal["p0", "p1", "p2", "p3", "p4"]
# Mapowany jest tylko str: [] i {} dałyby TypeError przy wyszukiwaniu w słowniku, a 5 i None mają skończyć jako 422.
PriorityIn = Annotated[Priority, BeforeValidator(lambda v: LEGACY_PRIORITY.get(v, v) if isinstance(v, str) else v)]
Icon = Literal["work", "home", "shopping", "study", "mail", "health", "finance", "sport", "code", "other"]
Color = Annotated[str, StringConstraints(pattern=r"^#[0-9A-Fa-f]{6}$")] | None
Progress = Annotated[int, Field(ge=0, le=100)] | None


class CategoryChange(BaseModel):
    """Zmiana kategorii wysyłana przez klienta (tworzenie, edycja, usunięcie)."""

    id: uuid.UUID
    name: Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=40)]
    icon: Icon
    color: Color = None
    updated_at: UtcMs
    is_deleted: bool = False
    base_version: int = 0


class CategoryOut(BaseModel):
    """Kategoria zwracana przez API."""

    model_config = ConfigDict(from_attributes=True)
    id: uuid.UUID
    name: str
    icon: Icon
    color: Color
    updated_at: UtcMs
    is_deleted: bool
    version: int


class TaskChange(BaseModel):
    """Zmiana zadania wysyłana przez klienta (tworzenie, edycja, usunięcie)."""

    id: uuid.UUID
    title: Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=200)]
    description: str = ""
    status: Status
    priority: PriorityIn = "p1"
    due_date: date | None = None
    category_id: uuid.UUID | None = None
    progress: Progress = None
    updated_at: UtcMs
    is_deleted: bool = False
    base_version: int = 0
    auto_purge: bool = False  # nie kolumna; serwer honoruje tylko dla zadania done, nieruszanego od 72 h

    @model_validator(mode="after")
    def _done_means_full(self):
        """Odrzuca zadanie done z postępem innym niż null lub 100.

        Returns:
            TaskChange: ta sama instancja.

        Raises:
            ValueError: gdy status to done, a progress nie jest null ani 100 (API zwraca 422).
        """
        if self.status == "done" and self.progress not in (None, 100):
            raise ValueError("done requires progress null or 100")
        return self


class TaskOut(BaseModel):
    """Zadanie zwracane przez API."""

    model_config = ConfigDict(from_attributes=True)
    id: uuid.UUID
    title: str
    description: str
    status: Status
    priority: Priority
    due_date: date | None
    category_id: uuid.UUID | None
    progress: Progress
    updated_at: UtcMs
    is_deleted: bool
    version: int


class Applied(BaseModel):
    """Potwierdzenie zastosowanej zmiany: id i nowa wersja wiersza."""

    id: uuid.UUID
    version: int


class Conflict(BaseModel):
    """Konflikt zadania: rozstrzygnięcie i aktualny stan serwera."""

    id: uuid.UUID
    resolution: Literal["client_won", "server_won"]
    server_task: TaskOut


class CategoryConflict(BaseModel):
    """Konflikt kategorii: rozstrzygnięcie i aktualny stan serwera."""

    id: uuid.UUID
    resolution: Literal["client_won", "server_won"]
    server_category: CategoryOut


class SyncRequest(BaseModel):
    """Żądanie /sync: kursor since, epoka bazy klienta oraz zmiany kategorii i zadań do wypchnięcia."""

    since: int = 0
    db_epoch: str | None = None
    category_changes: list[CategoryChange] = []
    changes: list[TaskChange] = []


class SyncResponse(BaseModel):
    """Odpowiedź /sync: wyniki zmian klienta, zmiany serwera od kursora, nowy kursor i flaga full_resync."""

    category_applied: list[Applied]
    category_conflicts: list[CategoryConflict]
    category_changes: list[CategoryOut]
    applied: list[Applied]
    conflicts: list[Conflict]
    changes: list[TaskOut]
    cursor: int
    db_epoch: str
    full_resync: bool
