# BriksBan: dokumentacja serwisowa i powykonawcza

Stan na 8.12.2026, po etapie 8 z `PLAN.md`. Dokument opisuje kod w obecnej postaci: aplikację kliencką `client/`, backend `server/` i konfigurację `docker-compose.yml`. Numery linii w odwołaniach mogą się przesunąć przy kolejnych zmianach. Nazwy plików i funkcji są stałym punktem odniesienia.

Spis treści:

1. Przegląd architektury systemu
2. Backend (`server/`)
3. Aplikacja kliencka (`client/`)
4. Serwisowanie i diagnostyka (runbook)
5. Wdrożenie od zera na czystym Proxmoxie

---

## 1. Przegląd architektury systemu

### 1.1 Jak działa całość

BriksBan to tablica Kanban dla jednego użytkownika, z trzema kolumnami: Plan, In Progress i Done. Klient jest napisany we Flutterze i działa na Windows i Androidzie. Każde urządzenie trzyma pełną kopię danych w lokalnej bazie SQLite, obsługiwanej przez bibliotekę Drift. Interfejs czyta i zapisuje tylko lokalną bazę, więc aplikacja działa tak samo bez sieci.

Synchronizacja odbywa się w tle. `SyncService` zbiera rekordy oznaczone jako niewysłane (`isDirty`), wysyła je jednym żądaniem `POST /sync` do backendu FastAPI i w tej samej odpowiedzi dostaje zmiany z innych urządzeń. Backend przechowuje stan wspólny w PostgreSQL 17. Oba procesy serwera (API i baza) działają w kontenerach Dockera na maszynie wirtualnej.

Między urządzeniami a serwerem nie ma kont ani TLS. Ochroną jest prywatna sieć Tailscale: API nasłuchuje tylko na adresie, który podasz w `API_BIND_IP` (domyślnie `127.0.0.1`). W produkcji jest to adres Tailscale maszyny wirtualnej, więc do API dostają się tylko urządzenia zalogowane do tej samej sieci tailnet.

Każdy zapis po stronie serwera dostaje numer z jednej sekwencji PostgreSQL (`task_seq`). Klient pamięta największy numer, jaki już widział (kursor), i przy następnej synchronizacji prosi tylko o nowsze rekordy. Konflikty między urządzeniami rozstrzyga reguła LWW (last write wins): wygrywa zapis z późniejszym `updated_at`.

### 1.2 Przepływ danych

```mermaid
flowchart LR
    subgraph Urządzenie["Urządzenie (Windows / Android)"]
        UI["UI: Tablica, Lista,<br/>Szczegóły, Ustawienia"]
        Repo["TaskRepository<br/>(walidacja, transakcje)"]
        DB[("SQLite / Drift<br/>briksban.sqlite")]
        Sync["SyncService<br/>(co 30 s, 2 s po zmianie)"]
        Api["ApiClient<br/>(http, JSON)"]
        UI -- "akcje użytkownika" --> Repo
        Repo -- "zapis + isDirty" --> DB
        DB -- "strumienie watch*" --> UI
        Repo -- "localChanges" --> Sync
        Sync <--> DB
        Sync --> Api
    end
    Api <-- "POST /sync (HTTP, Tailscale)" --> FastAPI
    subgraph VM["VM Debian (Docker)"]
        FastAPI["FastAPI (uvicorn :8000)<br/>apply_change, LWW"]
        PG[("PostgreSQL 17<br/>wolumen pgdata")]
        FastAPI <--> PG
    end
```

Ten sam przepływ w skrócie tekstowym:

```
UI -> TaskRepository -> SQLite (Drift) <-> SyncService -> ApiClient <-> REST API (FastAPI) <-> PostgreSQL
```

Ekrany nie wywołują SQL ani HTTP bezpośrednio. Odczyt idzie przez strumienie `watchTasks()`, `watchCategories()` i `watchPendingCount()`, które Drift odświeża po każdym zapisie. Zapis idzie przez metody `TaskRepository`, a ten emituje zdarzenie `localChanges`. `SyncService` nasłuchuje go i uruchamia synchronizację 2 sekundy po ostatniej zmianie.

### 1.3 Konfiguracja środowiskowa

W projekcie są dwa pliki `.env`, oba w `.gitignore`. Każdy ma wzór `.env.example` obok siebie.

| Plik | Kto go czyta | Klucze | Uwagi |
|---|---|---|---|
| `.env` (katalog główny, obok `docker-compose.yml`) | Docker Compose przy `docker compose up` | `POSTGRES_USER`, `POSTGRES_PASSWORD`, `POSTGRES_DB`, opcjonalnie `API_BIND_IP` | Bez trzech pierwszych kluczy Compose kończy się błędem `set POSTGRES_PASSWORD in .env (see .env.example)`. Backend nie ma osobnego pliku `server/.env`. |
| `client/.env` | aplikacja Flutter, jako asset wkompilowany w paczkę | `API_BASE_URL`, `API_BASE_URL_ANDROID` | Zmiana wymaga ponownego zbudowania aplikacji. Plik musi istnieć, bo `pubspec.yaml` deklaruje go jako asset. Nie trzymaj w nim sekretów: każdy, kto ma paczkę aplikacji, może go odczytać. |

Zmiennej `DATABASE_URL` nie wpisuje się do `.env`. Compose składa ją dla kontenera `api` z trzech zmiennych `POSTGRES_*`:

```yaml
DATABASE_URL: postgresql+psycopg://${POSTGRES_USER}:${POSTGRES_PASSWORD}@db:5432/${POSTGRES_DB}
```

Gdy uruchamiasz backend poza Dockerem (np. do debugowania), ustaw `DATABASE_URL` samodzielnie. Bez niej `server/app/db.py` przerywa start wyjątkiem `RuntimeError: DATABASE_URL is not set`.

Port API jest publikowany jako `"${API_BIND_IP:-127.0.0.1}:8000:8000"`. Bez `API_BIND_IP` API jest dostępne tylko z tej samej maszyny. Emulator Androida i tak do niego trafia, bo jego adres `10.0.2.2` prowadzi na loopback komputera. W produkcji `API_BIND_IP` to adres z `tailscale ip -4`. PostgreSQL nie publikuje żadnego portu na zewnątrz kontenerów.

Klient ustala adres serwera w `client/lib/data/config.dart` (`loadApiBaseUrl()`), w tej kolejności:

1. `--dart-define=API_BASE_URL=...` przy budowaniu lub uruchamianiu;
2. `client/.env`: na Androidzie najpierw `API_BASE_URL_ANDROID`, potem `API_BASE_URL`; na Windows tylko `API_BASE_URL`;
3. domyślnie `http://localhost:8000`.

Na końcu adres traci spacje i końcowe ukośniki (`trimUrl`). Adresu nie da się zmienić w interfejsie aplikacji.

---

## 2. Backend (`server/`)

### 2.1 Struktura plików

| Plik | Rola |
|---|---|
| `app/main.py` | Aplikacja FastAPI: start (`lifespan`), wszystkie endpointy, w tym `/sync`. |
| `app/models.py` | Modele SQLAlchemy 2.0: `ServerMeta`, `Category`, `Task`, sekwencja `task_seq`, ograniczenia `CHECK`. |
| `app/schemas.py` | Schematy Pydantic v2 dla wejścia i wyjścia: walidacja, normalizacja czasu do UTC, mapowanie starych priorytetów. |
| `app/sync.py` | `apply_change()`: jedna funkcja zapisu z rozstrzyganiem konfliktów, wspólna dla REST i `/sync`. |
| `app/db.py` | Połączenie z bazą (`DATABASE_URL`), fabryka sesji `get_db`, blokada zapisu `lock()`. |
| `tests/test_api.py` | Testy pytest wykonywane na działającym API. |
| `Dockerfile` | Obraz `python:3.13-slim`, instalacja `requirements.txt`, start `uvicorn app.main:app --host 0.0.0.0 --port 8000`. |
| `requirements.txt` | fastapi 0.115.6, uvicorn 0.34.0, SQLAlchemy 2.0.36, psycopg[binary] 3.2.3, pydantic 2.10.4. |
| `requirements-dev.txt` | pytest 8.3.4, httpx 0.28.1 (tylko do testów). |

Wewnątrz kontenera uvicorn słucha na `0.0.0.0:8000`. Na hoście widać go tylko pod adresem z `API_BIND_IP`.

### 2.2 Schemat bazy PostgreSQL

Tabele tworzy `Base.metadata.create_all()` przy każdym starcie. Nie ma Alembica. `create_all` dodaje brakujące tabele, ale nie zmienia kolumn istniejących. Zmiana schematu wymaga więc ręcznego `ALTER TABLE` albo, w środowisku deweloperskim, `docker compose down -v`.

Tabela `tasks`:

| Kolumna | Typ | NULL | Domyślnie | Uwagi |
|---|---|---|---|---|
| `id` | `UUID` | nie | | klucz główny, nadawany przez klienta |
| `title` | `VARCHAR(200)` | nie | | |
| `description` | `TEXT` | nie | `''` | |
| `status` | `VARCHAR(16)` | nie | | `ck_status`: `plan`, `in_progress`, `done` |
| `priority` | `VARCHAR(8)` | nie | | `ck_priority`: `p0`..`p4` |
| `due_date` | `DATE` | tak | | sama data, bez godziny |
| `category_id` | `UUID` | tak | | klucz obcy do `categories.id`, indeks `ix_tasks_category_id` |
| `progress` | `SMALLINT` | tak | | `ck_progress`: `progress BETWEEN 0 AND 100`; NULL oznacza wyłączony pasek |
| `updated_at` | `TIMESTAMPTZ` | nie | | czas ostatniej zmiany podany przez klienta, podstawa LWW |
| `is_deleted` | `BOOLEAN` | nie | `false` | soft delete (tombstone) |
| `version` | `INTEGER` | nie | | 1 przy utworzeniu, +1 przy każdym przyjętym zapisie |
| `seq` | `BIGINT` | nie | | z `task_seq`, indeks `ix_tasks_seq` |

Dodatkowo `ck_progress_done`: `status <> 'done' OR progress IS NULL OR progress = 100`. Zadanie w Done ma albo pełny postęp, albo pasek wyłączony.

Tabela `categories`:

| Kolumna | Typ | NULL | Domyślnie | Uwagi |
|---|---|---|---|---|
| `id` | `UUID` | nie | | klucz główny |
| `name` | `VARCHAR(40)` | nie | | |
| `icon` | `VARCHAR(16)` | nie | | `ck_icon`: `work`, `home`, `shopping`, `study`, `mail`, `health`, `finance`, `sport`, `code`, `other` |
| `color` | `VARCHAR(7)` | tak | | `#RRGGBB`; NULL oznacza kolor domyślny ikony |
| `updated_at` | `TIMESTAMPTZ` | nie | | |
| `is_deleted` | `BOOLEAN` | nie | `false` | |
| `version` | `INTEGER` | nie | | |
| `seq` | `BIGINT` | nie | | z tej samej `task_seq`, indeks `ix_categories_seq` |

Tabela `server_meta` (`key TEXT` jako klucz główny, `value TEXT`) ma jeden wiersz: `db_epoch`. Jest to losowy UUID tworzony przy pierwszym starcie na pustej bazie. Identyfikuje konkretną instancję danych. Po `docker compose down -v` powstaje nowa baza i nowy `db_epoch`, a klienci wiedzą wtedy, że ich kursor dotyczy innej historii.

Sekwencja `task_seq` numeruje zapisy w obu tabelach. Kursor synchronizacji to maksimum `seq` z obu tabel. Numer zużywa też zapis odrzucony jako konflikt, więc w ciągu zdarzają się dziury. Klientom to nie przeszkadza, bo pytają o `seq > kursor`.

Wszystkie zapisy (REST i `/sync`) zaczynają się od `lock(db)`, czyli `SELECT pg_advisory_xact_lock(1)`. Blokada trwa do końca transakcji, więc w danej chwili zapisuje tylko jedna transakcja. Dzięki temu kolejność numerów `seq` jest kolejnością zatwierdzeń, a klient nie pominie rekordu zapisanego przez równoległą transakcję o niższym numerze. Odczyty `GET` nie biorą blokady.

### 2.3 Start serwera (`lifespan`)

Przy każdym starcie kontenera `api`, w jednej transakcji pod blokadą:

1. `create_all` tworzy brakujące tabele i sekwencję.
2. Migracja priorytetów: usuwa `ck_priority`, zamienia stare wartości (`high`→`p1`, `medium`→`p3`, `low`→`p4`, `p5`→`p4`) z podbiciem `version` i nowym `seq`, potem zakłada `ck_priority` z powrotem. Na aktualnych danych nic nie zmienia.
3. Seed kategorii: Dom (`home`), Praca (`work`) i Zakupy (`shopping`) o stałych identyfikatorach `00000000-0000-4000-8000-000000000001`, `...002` i `...003`. Dodaje tylko brakujące. Usunięta kategoria startowa (tombstone) liczy się jako obecna i nie wraca.
4. Gdy w `server_meta` nie ma `db_epoch`, tworzy go.

Jeśli start się nie powiedzie, uvicorn kończy działanie, a `docker compose ps` pokaże kontener `api` jako zatrzymany. Przyczynę widać w `docker compose logs api`.

### 2.4 Walidacja wejścia (Pydantic)

Wspólne typy w `schemas.py`:

| Typ | Reguła |
|---|---|
| `UtcMs` | Data i czas ISO 8601. Bez strefy przyjmowany jako UTC, ze strefą przeliczany na UTC. W odpowiedzi zawsze `YYYY-MM-DDTHH:MM:SS.mmmZ`, z milisekundami. |
| `Status` | `plan`, `in_progress`, `done` |
| `PriorityIn` | Napis `high`, `medium`, `low` lub `p5` jest mapowany na nową skalę. Każda inna wartość musi być jednym z `p0`..`p4`. Liczba, `null`, lista czy obiekt kończą się kodem 422. |
| `Color` | `null` albo `^#[0-9A-Fa-f]{6}$` |
| `Progress` | `null` albo liczba całkowita 0..100 |

`TaskChange`, czyli zadanie wysyłane przez klienta:

```json
{
  "id": "uuid",
  "title": "1..200 znaków po obcięciu spacji",
  "description": "",
  "status": "plan | in_progress | done",
  "priority": "p0..p4 (domyślnie p1)",
  "due_date": "2026-12-24 | null",
  "category_id": "uuid | null",
  "progress": "0..100 | null",
  "updated_at": "2026-12-08T10:00:00.000Z",
  "is_deleted": false,
  "base_version": 0,
  "auto_purge": false
}
```

Walidator `_done_means_full` odrzuca `status: "done"` z postępem innym niż `null` lub 100. `base_version` to wersja, na której klient oparł zmianę; 0 oznacza nowy rekord. `auto_purge` nie jest kolumną. Oznacza tombstone utworzony przez automatyczne sprzątanie Done (pkt 2.6).

`CategoryChange` ma pola `id`, `name` (1..40 znaków po obcięciu spacji), `icon`, `color`, `updated_at`, `is_deleted` i `base_version`.

Odpowiedzi używają `TaskOut` i `CategoryOut`: te same pola treści oraz `version`, bez `base_version` i `auto_purge`.

### 2.5 Katalog endpointów

Ogólne zasady:
- odpowiedzi i ciała żądań są w JSON;
- identyfikatory w ścieżce muszą być poprawnymi UUID, inaczej serwer zwraca 422;
- błędy walidacji mają standardowy format FastAPI: `{"detail": [ {"loc": [...], "msg": "...", "type": "..."} ]}` z kodem 422;
- klient Flutter używa tylko `GET /health` i `POST /sync`; pozostałe endpointy służą testom, diagnostyce i ręcznym poprawkom.

#### `GET /health`

Sprawdza połączenie z bazą (`SELECT 1`).

- 200: `{"status": "ok", "db": true, "db_epoch": "05c60b8d-..."}`
- 503: `{"status": "error", "db": false}`, gdy baza nie odpowiada.

Z tego endpointu korzysta healthcheck kontenera `api` w Compose i przycisk „Sprawdź połączenie” w Ustawieniach.

#### `GET /tasks`

Lista zadań posortowana po `seq`.

- Zapytanie: `include_deleted` (bool, domyślnie `false`). Z `true` lista obejmuje też tombstone'y.
- 200: tablica `TaskOut`.

#### `GET /tasks/{id}`

Jedno zadanie, także usunięte.

- 200: `TaskOut`.
- 404: `{"detail": "not_found"}`.

#### `POST /tasks`

Tworzy zadanie z identyfikatorem podanym przez klienta.

- Ciało: `TaskChange`; `base_version` jest pomijane.
- 201: `TaskOut` z `version: 1`.
- 409: `{"detail": "already_exists"}`, gdy rekord o tym `id` istnieje, także jako tombstone.
- 422: błąd walidacji.

#### `PUT /tasks/{id}`

Zmienia zadanie, jeśli `base_version` zgadza się z aktualną wersją. Endpoint nie stosuje LWW: przy niezgodnej wersji zawsze zwraca konflikt.

- Ciało: `TaskChange`; `id` z ciała jest zastępowane identyfikatorem ze ścieżki.
- 200: `TaskOut` z `version` o 1 większym.
- 404: brak zadania.
- 409: `{"detail": "version_conflict", "server_task": {TaskOut}}`.
- 422: błąd walidacji.

#### `DELETE /tasks/{id}?base_version=N`

Soft delete: ustawia `is_deleted = true` i `updated_at` na teraz, podbija `version` i `seq`. Wiersz zostaje w bazie, żeby inne urządzenia dowiedziały się o usunięciu.

- Zapytanie: `base_version` (int, wymagane; bez niego 422).
- 200: `TaskOut` tombstone'a.
- 404, 409 (`version_conflict` jak w `PUT`).

#### `GET /categories`, `GET /categories/{id}`

Działają jak odpowiedniki dla zadań: `include_deleted`, sortowanie po `seq`, 200 lub 404.

#### `POST /categories`

- Ciało: `CategoryChange`.
- 201: `CategoryOut` z `version: 1`.
- 409 `already_exists`, 422.

#### `PUT /categories/{id}`

- 200: `CategoryOut`.
- 404.
- 409: `{"detail": "version_conflict", "server_category": {CategoryOut}}`.
- 422.

#### `DELETE /categories/{id}?base_version=N`

Soft delete kategorii. W tej samej transakcji wszystkie zadania z tą kategorią (także usunięte) dostają `category_id = null`, nowe `updated_at`, `version + 1` i nowy `seq`. Tylko ten endpoint czyści przypisania. Usunięcie kategorii przez `/sync` ich nie czyści, bo klient robi to sam (pkt 3.3).

- 200: `CategoryOut` tombstone'a.
- 404, 409, 422.

#### `POST /sync`

Jedno wywołanie wysyła lokalne zmiany i pobiera zmiany z serwera.

Żądanie (`SyncRequest`):

```json
{
  "since": 128,
  "db_epoch": "05c60b8d-... | null",
  "category_changes": [ CategoryChange, ... ],
  "changes": [ TaskChange, ... ]
}
```

Wszystkie pola są opcjonalne: `since` domyślnie 0, listy domyślnie puste.

Odpowiedź 200 (`SyncResponse`):

```json
{
  "category_applied":   [ {"id": "uuid", "version": 3} ],
  "category_conflicts": [ {"id": "uuid", "resolution": "server_won", "server_category": CategoryOut} ],
  "category_changes":   [ CategoryOut, ... ],
  "applied":            [ {"id": "uuid", "version": 5} ],
  "conflicts":          [ {"id": "uuid", "resolution": "client_won", "server_task": TaskOut} ],
  "changes":            [ TaskOut, ... ],
  "cursor": 131,
  "db_epoch": "05c60b8d-...",
  "full_resync": false
}
```

Kody: 200, a przy błędzie walidacji dowolnego rekordu 422. Jeden błędny rekord odrzuca całe żądanie i serwer niczego nie zapisuje. Konflikty nie zmieniają kodu odpowiedzi, trafiają do list `*conflicts`.

### 2.6 Algorytm synchronizacji i konfliktów

`/sync` w `main.py`, krok po kroku:

1. Bierze blokadę `pg_advisory_xact_lock(1)` i odczytuje `db_epoch`.
2. Liczy `max_seq` w obu tabelach, zanim zastosuje cokolwiek z żądania.
3. Ustala `full_resync`. Wynosi on `true`, gdy spełniony jest jeden z warunków:
   - klient podał `db_epoch` inny niż serwer (baza została odtworzona albo to inny serwer);
   - klient nie podał `db_epoch`, a `since > 0` (klient sprzed epok albo nieznana historia);
   - `since > max_seq` (kursor z przyszłości, czyli z innej bazy).

   Przy `full_resync` serwer przyjmuje `since = 0` i odsyła wszystko.
4. Najpierw kategorie, potem zadania, bo zadanie może wskazywać na kategorię z tego samego żądania. Każdą zmianę przepuszcza przez `apply_change()`.
   - Przyjęta zmiana trafia do `applied` z nową wersją.
   - Jeśli był konflikt, trafia też do `conflicts` z aktualnym wierszem serwera.
5. Po każdej tabeli `flush` i odczyt wszystkich wierszy z `seq > since`, łącznie z tombstone'ami i zapisami z tego samego żądania.
6. `cursor` to maksimum `seq` po zapisie. Odpowiedź zawiera też `db_epoch` i `full_resync`. Na końcu jeden `commit`, więc żądanie zapisuje się w całości albo wcale.

`apply_change(db, model, ch, fields)` w `sync.py` zwraca trójkę `(wiersz, przyjęto, rozstrzygnięcie)`:

1. Jeśli zadanie wskazuje kategorię, której serwer nie zna, `category_id` zamienia się na `null`. Bez tego klucz obcy wywołałby błąd 500.
2. Pobiera nowy numer z `task_seq`.
3. Brak wiersza: wstawia nowy z `version = 1`. Wynik `(wiersz, True, None)`.
4. Zmiana z `auto_purge = true` (tombstone z automatycznego sprzątania Done):
   - przyjęta tylko wtedy, gdy wiersz na serwerze ma `status = 'done'`, nie jest usunięty i jego `updated_at` jest co najmniej 72 godziny starsze od `updated_at` tombstone'a;
   - w każdym innym przypadku wynik to `server_won` z aktualnym wierszem.

   Chroni to zadanie, które ktoś na innym urządzeniu ponownie otworzył albo niedawno zmienił, przed skasowaniem przez stary tombstone z urządzenia, które było długo offline. Przyjęte auto-purge nie jest konfliktem.
5. Zwykła zmiana z `base_version` różnym od `version` na serwerze (ktoś zmienił rekord w międzyczasie):
   - `ch.updated_at > row.updated_at`: wygrywa klient, zmiana jest zapisana, a rozstrzygnięcie to `client_won`;
   - w przeciwnym razie, także przy remisie, wygrywa serwer (`server_won`) i nic się nie zapisuje.
6. Zapis: kopiuje pola treści (dla zadań `title`, `description`, `status`, `priority`, `due_date`, `category_id`, `progress`, `updated_at`, `is_deleted`; dla kategorii `name`, `icon`, `color`, `updated_at`, `is_deleted`), podbija `version` i ustawia nowy `seq`.

Usunięcie zawsze ustawia `is_deleted = true` i nie kasuje wiersza. Tombstone podlega tym samym regułom wersji i LWW co edycja, więc późniejsza edycja z innego urządzenia może go cofnąć. Tombstone'y nie są nigdy fizycznie usuwane.

`client_won` daje dwa wpisy dla tego samego `id`: jeden w `applied` i jeden w `conflicts`. Klient liczy go jako konflikt w statystyce.

---

## 3. Aplikacja kliencka (`client/`)

### 3.1 Struktura

```
client/
  .env, .env.example         adres API (asset)
  pubspec.yaml               Flutter SDK ^3.14.2; drift 2.35, drift_flutter 0.3, http 1.6, uuid 4.6, intl 0.20, material_ui 1.1
  lib/main.dart              start aplikacji
  lib/data/                  database.dart (+ database.g.dart), task_repository.dart, sync_service.dart, api_client.dart, config.dart
  lib/ui/                    app.dart, board_screen.dart, list_screen.dart, task_detail_screen.dart, settings_screen.dart, progress_flow.dart, theme.dart
  lib/ui/widgets/            12 komponentów (pkt 3.6)
  test/data/, test/ui/       testy (pkt 4.1)
```

`database.g.dart` jest generowany. Po każdej zmianie w `database.dart` trzeba uruchomić `dart run build_runner build --delete-conflicting-outputs`.

`main.dart` przy starcie:
1. Wczytuje adres API (`loadApiBaseUrl`).
2. Otwiera bazę (`AppDatabase.open()`). Migracje wykonują się przy pierwszym zapytaniu.
3. Tworzy `TaskRepository` i `SyncService`, wywołuje `start()` i uruchamia `BriksBanApp`.

Pierwsza synchronizacja rusza od razu przy starcie.

### 3.2 Lokalna baza SQLite (Drift)

Plik bazy tworzy `driftDatabase(name: 'briksban')`. Na Windows jest to `%USERPROFILE%\Documents\briksban.sqlite`. Na Androidzie baza leży w prywatnym katalogu aplikacji `pl.briksban.briksban` i znika po `adb shell pm clear pl.briksban.briksban` albo po wyczyszczeniu danych aplikacji w ustawieniach telefonu.

Typy wyliczeniowe:
- `TaskStatus`: `plan`, `inProgress`, `done`; na serwer idą jako `plan`, `in_progress`, `done`.
- `TaskPriority`: `p0`, `p1`, `p2`, `p3`, `p4`. P0 jest najpilniejszy, P1 to domyślny „zwykły”.
- `CategoryIcon`: 10 ikon, takie same jak na serwerze.

Tabela `Tasks`:

| Kolumna | Typ | Domyślnie | Uwagi |
|---|---|---|---|
| `id` | text, PK | | UUID v4 nadawany lokalnie |
| `title` | text | | |
| `description` | text | `''` | |
| `status` | text (enum) | | |
| `priority` | text (enum) | | |
| `dueDate` | dateTime, NULL | | lokalna północ, bez godziny |
| `categoryId` | text, NULL | | klucz obcy do `Categories.id` |
| `progress` | int, NULL | | `CHECK (progress BETWEEN 0 AND 100)` |
| `updatedAt` | dateTime | | UTC, z dokładnością do milisekund |
| `isDeleted` | bool | `false` | tombstone |
| `version` | int | `0` | ostatnia wersja potwierdzona przez serwer; 0 = rekord nigdy nie był na serwerze |
| `isDirty` | bool | `true` | rekord czeka na wysłanie |
| `localRevision` | int | `0` | licznik lokalnych zmian |
| `autoPurge` | bool | `false` | tombstone z automatycznego sprzątania Done |

Tabela ma też ograniczenie `CHECK (status <> 'done' OR progress IS NULL OR progress = 100)`, takie samo jak na serwerze.

Tabela `Categories` ma `id`, `name`, `icon`, `color` (NULL = kolor domyślny ikony), `updatedAt`, `isDeleted`, `version`, `isDirty` i `localRevision`, z tymi samymi znaczeniami.

Tabela `KeyValues` (`key` PK, `value`) pełni rolę stanu synchronizacji. W poleceniach bywa nazywana `SyncState`, ale w kodzie nazywa się `KeyValues`. Trzyma trzy klucze:
- `cursor`: ostatni `cursor` z serwera;
- `db_epoch`: epoka bazy serwera, do której należy kursor;
- `cursor_url`: adres serwera, z którym zsynchronizowano kursor.

Relacje: jedno zadanie ma co najwyżej jedną kategorię. Drift włącza klucze obce poleceniem `PRAGMA foreign_keys = ON` przy każdym otwarciu bazy. Nie ma dodatkowych indeksów poza kluczami głównymi. Dla kilkuset zadań wystarcza to z dużym zapasem.

Pola techniczne w praktyce:

| Pole | Kto zmienia | Do czego służy |
|---|---|---|
| `updatedAt` | każda lokalna zmiana (czas urządzenia); synchronizacja kopiuje wartość z serwera | porównanie LWW na serwerze; wyświetlana jako „Ostatnia zmiana” |
| `isDirty` | lokalna zmiana ustawia `true`; synchronizacja zeruje po potwierdzeniu | kolejka do wysłania i licznik „oczekujące” |
| `version` | tylko synchronizacja | `base_version` następnego wysłania; wykrywanie konfliktów na serwerze |
| `localRevision` | +1 przy każdej lokalnej zmianie, w tej samej transakcji | sprawdzenie, czy rekord nie zmienił się w czasie żądania HTTP (pkt 3.4) |
| `isDeleted` | usunięcie, purge, synchronizacja | ukrycie rekordu w UI bez utraty informacji o usunięciu |
| `autoPurge` | `purgeOldDone` ustawia `true`, każda inna zmiana `false` | serwer przyjmuje taki tombstone tylko dla starego Done |

Wersje schematu i migracje (`schemaVersion = 5`):
- `onCreate` tworzy tabele i seed: Dom, Praca, Zakupy o tych samych identyfikatorach co na serwerze, z `isDirty = false` i `version = 0`. Pierwsza synchronizacja nadpisuje je wersją serwera, więc nie powstają duplikaty.
- Aktualizacja z wersji niższej niż 2 kasuje wszystkie tabele i zakłada je od nowa (dotyczy tylko baz z najwcześniejszych testów).
- Z wersji 2: mapowanie `high`/`medium`/`low` na `p1`/`p3`/`p4`.
- Z wersji 2 i 3: `p5` na `p4`.
- Z wersji niższej niż 5:
  - dodanie kolumn `localRevision` i `autoPurge`;
  - poprawa wierszy łamiących nowe reguły postępu (Done z postępem dostaje 100, wartości spoza zakresu są przycinane);
  - przebudowa tabeli `tasks` z nowymi `CHECK`.

### 3.3 `TaskRepository`: logika biznesowa

`TaskRepository(AppDatabase db)` to jedyne miejsce, w którym UI zmienia dane. Każda metoda zapisu ustawia `updatedAt` na teraz (UTC, w milisekundach), `isDirty = true`, zwiększa `localRevision` o 1, zdejmuje `autoPurge` i emituje `localChanges`. Odczyt z oceną warunku i zapis są w jednej transakcji Drift.

Wyjątki:
- `ValidationException(message)`: błędne dane; `toString()` zwraca polski komunikat gotowy do pokazania;
- `TaskConflict(Task? current)` i `CategoryConflict(Category? current)`: rekord zmienił się w tle (pkt K01 poniżej); `current` to stan bieżący albo `null`, gdy wiersza nie ma;
- `StateError('Zadanie w Done ma postęp 100%')`: próba ustawienia częściowego postępu zadaniu w Done.

Reguły walidacji:

| Reguła | Komunikat |
|---|---|
| tytuł po obcięciu spacji ma 1..200 znaków | `Tytuł musi mieć od 1 do 200 znaków` |
| postęp `null` albo 0..100 | `Postęp musi być w zakresie 0–100` |
| nazwa kategorii po obcięciu spacji ma 1..40 znaków | `Nazwa kategorii musi mieć od 1 do 40 znaków` |
| kolor `null` albo `#RRGGBB` | `Kolor musi mieć postać #RRGGBB` |

Niezmiennik postępu: jeśli status to Done i postęp nie jest `null`, repozytorium zapisuje 100. Częściowy postęp w Done odrzuca `setProgress`, a gdyby coś to obeszło, zatrzyma to `CHECK` w SQLite.

Odczyt:

| Sygnatura | Działanie |
|---|---|
| `Stream<List<Task>> watchTasks()` | zadania bez tombstone'ów, posortowane `compareTasks` |
| `static int compareTasks(Task a, Task b)` | Kolejność: najpierw zadania z terminem. Wśród nich dzień terminu rosnąco (godzina się nie liczy). Potem priorytet od P0 do P4, tytuł bez rozróżniania wielkości liter, na końcu `id`, żeby kolejność była stabilna. |
| `Stream<Task?> watchTask(String id)`, `Future<Task?> getTask(String id)` | jedno zadanie, także usunięte |
| `Stream<int> watchPendingCount()` | liczba rekordów `isDirty` w obu tabelach |
| `Stream<List<Category>> watchCategories()` | kategorie bez tombstone'ów, po nazwie |
| `Future<int> countTasksInCategory(String id)` | liczba nieusuniętych zadań w kategorii (do dialogu usuwania) |
| `Stream<void> get localChanges` | zdarzenie po każdym lokalnym zapisie |

Zapis zadań:

| Sygnatura | Działanie |
|---|---|
| `Future<String> createTask({required String title, String description = '', TaskStatus status = plan, TaskPriority priority = p1, DateTime? dueDate, String? categoryId, int? progress})` | Waliduje dane, nadaje UUID v4, obcina termin do daty, ustawia `localRevision = 1`. Zwraca `id`. |
| `Future<void> updateTask(Task task, {Task? base})` | Zapisuje treść (tytuł, opis, status, priorytet, termin, kategoria, postęp, `isDeleted`), nigdy `version`. Z `base`: w transakcji porównuje treść bieżącego wiersza z `base` i przy różnicy, braku wiersza albo tombstonie rzuca `TaskConflict`. Bez `base` nadpisuje świadomie, także przywraca usunięte zadanie, jeśli `task.isDeleted == false`. |
| `Future<void> moveTask(String id, TaskStatus status, {int? progress})` | Zmienia status. Bez `progress` zachowuje dotychczasowy. W Done postęp różny od `null` staje się 100. |
| `Future<void> setProgress(String id, int? progress)` | Ustawia postęp albo go wyłącza (`null`). W Done dopuszcza tylko `null` i 100. |
| `Future<void> deleteTask(String id)` | Soft delete. |
| `Future<int> purgeOldDone({DateTime? now})` | Automatyczne sprzątanie: zadania Done, nieusunięte, z `updatedAt` starszym niż 72 godziny dostają `isDeleted = true` i `autoPurge = true`. Warunek `status = done AND is_deleted = 0` jest powtórzony w `UPDATE`. Zwraca liczbę usuniętych. Woła ją wyłącznie `SyncService`, po każdej próbie synchronizacji. |

Wykrywanie zmian w tle (K01) porównuje treść, a nie numer wersji. Synchronizacja, która tylko potwierdza wcześniejszą zmianę, podbija `version` bez zmiany treści. Porównanie wersji dawałoby wtedy fałszywe konflikty.

Kategorie:

| Sygnatura | Działanie |
|---|---|
| `Future<String> createCategory({required String name, required CategoryIcon icon, String? color})` | waliduje dane i tworzy kategorię |
| `Future<void> updateCategory(Category c, {Category? base})` | Zmienia nazwę, ikonę i kolor. Z `base` działa jak `updateTask`: przy zmianie w tle rzuca `CategoryConflict`. Nie zmienia `isDeleted`, więc „Nadpisz moją wersją” przy kategorii usuniętej na innym urządzeniu jej nie przywraca. |
| `Future<void> deleteCategory(String id)` | W jednej transakcji: wszystkie zadania z tą kategorią dostają `categoryId = null` i stają się dirty, potem kategoria staje się tombstone'em. Klient czyści przypisania sam, bo `/sync` po stronie serwera tego nie robi. |

`Future<void> dispose()` zamyka strumień `localChanges`.

Metody zmieniające istniejący rekord nic nie robią, jeśli wiersza nie ma i nie podano `base`.

### 3.4 `SyncService`: synchronizacja

Konstruktor: `SyncService(AppDatabase db, TaskRepository repo, {http.Client? client, String serverUrl = 'http://localhost:8000'})`. Pole `serverUrl` jest publiczne i zmienne. Testy używają go do przełączania serwera.

Stan publikuje `ValueListenable<SyncStatus> status` z polami `phase`, `lastSyncAt`, `message` i `lastConflicts`. Fazy:

| `SyncPhase` | Kiedy |
|---|---|
| `idle` | przed pierwszą synchronizacją |
| `syncing` | trwa żądanie |
| `ok` | ostatnia próba się udała |
| `offline` | `SocketException`, `TimeoutException` albo `http.ClientException`; komunikat `Brak połączenia z serwerem` |
| `error` | każdy inny błąd, np. odpowiedź 422 (`Serwer odpowiedział 422`) |

Metody:

| Sygnatura | Działanie |
|---|---|
| `void start()` | Jednorazowo (kolejne wywołania nic nie robią): synchronizacja od razu, potem co 30 s i 2 s po ostatniej lokalnej zmianie (debounce `localChanges`). |
| `Future<SyncResult> syncNow()` | Jedna synchronizacja. Jeśli inna trwa albo serwis jest zamknięty, wraca od razu z zerowym wynikiem. `SyncResult` ma liczniki `pushed`, `pulled` i `conflicts`. |
| `Future<Duration> testConnection([String? url])` | `GET /health`; zwraca czas odpowiedzi albo rzuca `SyncException` z czytelnym komunikatem (`przekroczono czas oczekiwania`, `nieprawidłowy adres`, komunikat systemu). |
| `void dispose()` | Zatrzymuje timery i nasłuch. Od tej chwili nie zmienia `status`. Zamyka klienta HTTP, jeśli sam go utworzył. |

Przebieg `syncNow()`:

1. Ustawia fazę `syncing`.
2. Odczytuje rekordy `isDirty` z obu tabel i zapamiętuje ich `localRevision` z chwili wysłania.
3. Ustala parametry żądania:
   - jeśli `cursor_url` różni się od bieżącego adresu (inny serwer albo pierwsze uruchomienie), wysyła `since = 0` i `db_epoch = null` i traktuje cykl jako reset;
   - w przeciwnym razie wysyła zapisany `cursor` i `db_epoch`.
4. Wysyła `POST /sync` z limitem 10 s.
5. Stosuje odpowiedź w jednej transakcji, najpierw kategorie, potem zadania:
   - `applied`: zawsze zapisuje nową `version`. `isDirty` zeruje tylko wtedy, gdy `localRevision` się nie zmieniło. Jeśli użytkownik edytował rekord w trakcie żądania, nowa treść zostaje do wysłania w następnym cyklu.
   - `conflicts` z `server_won`: nadpisuje lokalny rekord wersją serwera, ale tylko przy niezmienionym `localRevision`. `client_won` nie wymaga działania, bo wersja z `applied` już jest zapisana.
   - `changes`: wstawia lub nadpisuje rekordy z serwera z pominięciem tych, które są lokalnie dirty; te wyśle następny cykl. `localRevision` zostaje lokalne.
   - Reset (`full_resync = true` albo zmiana adresu): każdy lokalny rekord, którego nie ma w odpowiedzi, dostaje `version = 0`, `isDirty = true` i `localRevision + 1`. Serwer go nie zna, więc trzeba go wysłać jako nowy.
   - Zapisuje `cursor`, `db_epoch` i `cursor_url`.
6. Po resecie od razu wykonuje drugi cykl, który wysyła oznaczone rekordy.
7. Ustawia fazę `ok` albo `offline`/`error`.
8. Na końcu, także po błędzie sieci, wywołuje `purgeOldDone()`. Kolejność jest celowa: najpierw pobranie świeżego stanu, potem sprzątanie. Zadanie ponownie otwarte na innym urządzeniu zdąży przyjść, zanim lokalna stara kopia Done zostanie usunięta.

Zapisy wykonywane przez synchronizację nie emitują `localChanges`, więc nie uruchamiają kolejnej synchronizacji.

### 3.5 `ApiClient` i `config.dart`

`ApiClient([http.Client? client])` tworzy własnego klienta HTTP, jeśli nie dostał zewnętrznego, i tylko takiego zamyka w `close()`.

| Sygnatura | Działanie |
|---|---|
| `Future<Map<String, dynamic>> sync(String baseUrl, int since, List<Category> categories, List<Task> tasks, {String? dbEpoch})` | `POST {baseUrl}/sync`, `content-type: application/json`, limit 10 s. Kod inny niż 200 daje `SyncException('Serwer odpowiedział <kod>')`. Treść jest dekodowana jako UTF-8. |
| `Future<Duration> health(String baseUrl)` | `GET {baseUrl}/health`, limit 5 s |

Funkcje mapujące `taskToWire`, `taskFromWire`, `categoryToWire` i `categoryFromWire` tłumaczą wiersze Drift na JSON kontraktu:
- nazwy pól w `snake_case`;
- termin jako `yyyy-MM-dd`;
- `updated_at` w UTC ISO 8601;
- `version` lokalne wysyłane jako `base_version`.

Rekordy pobrane z serwera trafiają do bazy jako czyste (`isDirty = false`, `autoPurge = false`).

`config.dart`:
- `loadApiBaseUrl()` ustala adres serwera według kolejności z pkt 1.3;
- `trimUrl(String)` obcina spacje i końcowe `/`;
- `parseEnv(String)` czyta format `KLUCZ=wartość`: pomija puste linie, komentarze `#` i linie bez `=`, zdejmuje cudzysłowy wokół wartości i dopuszcza `=` wewnątrz wartości.

### 3.6 Interfejs użytkownika (`client/lib/ui/`)

#### Powłoka i responsywność

`app.dart` (`BriksBanApp`, `_Shell`) uruchamia aplikację w ciemnym motywie z kropkowanym tłem (`GridBackground`). Trzy zakładki (Tablica, Lista, Ustawienia) są w `IndexedStack`, więc przy przełączaniu zachowują stan.

| Szerokość okna | Zachowanie |
|---|---|
| od 1100 px | nawigacja jako pionowy pasek 80 px po lewej, z przyciskiem „Nowe zadanie” na górze |
| poniżej 1100 px | dolny pasek nawigacji (64 px plus dolny inset systemu), przycisk „+” jako FAB, ukryty w Ustawieniach |
| od 720 px (Tablica) | trzy kolumny obok siebie, przeciąganie myszą |
| poniżej 720 px (Tablica) | jedna kolumna na ekranie, przełącznik kolumn u góry, przesuwanie palcem, przeciąganie długim przytrzymaniem, „Przenieś do…” w menu karty |
| od 800 px (Szczegóły, Ustawienia) | dwa kafelki obok siebie, szerokość do 960 px |
| poniżej 800 px | jedna kolumna, szerokość do 640 px |

Nagłówki ekranów (`ScreenHeader`) są w `SafeArea` bez dolnej krawędzi. Dolny pasek Szczegółów jest w `SafeArea(top: false)`, a przyciski są w `Wrap`, więc na wąskim ekranie przechodzą do drugiej linii zamiast wychodzić poza ekran.

#### `BoardScreen` (Tablica)

Kolumny Plan, In Progress i Done z kartami zadań. Nad nimi pasek statystyk i filtr kategorii. Filtry działają tylko w pamięci:
- wybrane kategorie, w tym „Bez kategorii”;
- przełącznik „Pilne” w pasku statystyk, który pokazuje tylko zadania P0 albo po terminie.

Przeniesienie przez przeciągnięcie albo „Przenieś do…” idzie przez `moveWithRules`, czyli reguły R2 i R3. Pusta kolumna Plan ma przycisk „+ Dodaj zadanie”. Pusta kolumna Done wyjaśnia, że ukończone zadania znikają po 3 dniach.

#### `ListScreen` (Lista)

Jedna lista wszystkich nieusuniętych zadań z filtrami łączonymi przez AND:
- wyszukiwanie w tytule i opisie, bez rozróżniania wielkości liter;
- status i priorytet (wielokrotny wybór);
- termin: „Wszystkie”, „Po terminie”, „Dziś”, „7 dni”, „Bez terminu”;
- kategoria.

„7 dni” obejmuje dziś i 6 kolejnych dni. Funkcja `dueMatches` jest publiczna i przetestowana.

Sortowanie: „Termin i priorytet” (`compareTasks`, domyślne), „Priorytet”, „Kategoria”, „Ostatnia zmiana”. „Wyczyść filtry” zeruje wszystkie filtry razem z polem wyszukiwania, a sortowanie zostawia.

#### `TaskDetailScreen` (Szczegóły)

Otwiera go `openTask(context, repo, id, [status])`. Bez `id` tworzy nowe zadanie. Pola:
- tytuł (wymagany, do 200 znaków) i opis;
- status i priorytet jako segmentowe przełączniki na pełną szerokość;
- kategoria z listy (z pozycją „Bez kategorii”);
- termin z kalendarza (można go usunąć);
- przełącznik „Pasek postępu” z suwakiem i przyciskami 0/25/50/75/100%; w Done suwak jest zablokowany.

Pod formularzem widać stan synchronizacji rekordu („Oczekuje na synchronizację” albo „Zsynchronizowane, wersja N”) i datę ostatniej zmiany.

Obsługa zapisu:
- Flaga `_saving` jest ustawiana przed pierwszym `await`. Przyciski „Zapisz zadanie” i „Usuń zadanie” są wtedy nieaktywne, więc podwójne kliknięcie tworzy jedno zadanie.
- Błąd walidacji albo zapisu pokazuje się w SnackBarze, a formularz zachowuje wpisane dane.
- Błąd odczytu zadania daje komunikat z przyciskiem „Spróbuj ponownie”.

Zapis istniejącego zadania przekazuje do `updateTask` kopię zadania z chwili otwarcia (`base`). Jeśli rekord zmienił się w tle (synchronizacja przyniosła zmianę z innego urządzenia), pojawia się dialog:
- tytuł „Zadanie zmieniło się w tle”, a dla zadania usuniętego „Zadanie zostało usunięte na innym urządzeniu”;
- „Nadpisz moją wersją” zapisuje formularz bez `base`, a usunięte zadanie przywraca;
- „Odrzuć i wczytaj aktualną” wczytuje stan bieżący do formularza, a przy zadaniu usuniętym zamyka ekran.

Usunięcie zadania wymaga potwierdzenia („Usunąć zadanie?”).

#### `SettingsScreen` (Ustawienia)

Dwa kafelki:
- Kategorie: lista z edycją, usuwaniem i „Dodaj kategorię”. Usunięcie pyta o potwierdzenie i podaje, ile zadań zostanie bez kategorii, z polską odmianą liczebnika.
- Synchronizacja: faza, czas ostatniej synchronizacji, liczba oczekujących zmian, liczba konfliktów w ostatniej synchronizacji, komunikat błędu. Przyciski „Synchronizuj teraz” i „Sprawdź połączenie” (wynik „Serwer odpowiada (N ms)” albo „Brak odpowiedzi: ...”).

#### Reguły przejść statusów (`progress_flow.dart`)

Postęp jest opcjonalny. Reguły działają tylko dla zadań z włączonym paskiem:

| Reguła | Kiedy | Dialog | Wynik |
|---|---|---|---|
| R1 | postęp dochodzi do 100% (suwak, przycisk, +10% na karcie) poza Done | „Postęp wynosi 100%. Czy zadanie jest wykonane w całości? Przenieść je do Done?”, przyciski „Anuluj” i „Przenieś do Done” | potwierdzenie przenosi do Done ze 100%, „Anuluj” zostawia poprzedni postęp |
| R2 | przeniesienie do Done przy postępie poniżej 100% | „Postęp wynosi N%. Oznaczyć zadanie jako wykonane w 100% i przenieść do Done?”, przyciski „Anuluj” i „Oznacz i przenieś” | Done ze 100% albo bez zmian |
| R3 | wyjście z Done przy włączonym pasku | „Cofnięto do realizacji. Jaki jest aktualny postęp?” z suwakiem (start 100%), przyciski „Cofnij” i „Zatwierdź” | nowy status z wybranym postępem; „Cofnij” lub Esc zostawia zadanie w Done |

R2 i R3 są w jednej funkcji `decideTransition(context, from:, to:, progress:)`, która zwraca `(status, progress)` albo `null` przy anulowaniu. Używa jej `moveWithRules` (Tablica, karty) i przełącznik statusu w Szczegółach, więc oba miejsca zachowują się tak samo. R1 jest wywoływane bezpośrednio w karcie (`TaskCard`) i w formularzu, bo dotyczy zmiany postępu, a nie statusu.

#### Komponenty (`widgets/`)

| Komponent | Rola |
|---|---|
| `TaskCard` | Karta zadania. Górny wiersz: termin („dziś”, „jutro”, data; po terminie ikona ostrzeżenia), kategoria, ikona notatki, plakietka priorytetu. Niżej tytuł (2 linie) i „Przenieś do…”. Przy włączonym postępie pasek z przyciskami -10% i +10% oraz dialogiem dokładnej wartości. |
| `ProgressControls` | Suwak 0..100 z krokiem 5 i przyciski 0/25/50 oraz 75/100%. |
| `ProgressBar` | Pasek postępu 6 px z gradientem; w Done kolor „ok”. |
| `PriorityBadge` | Plakietka P0..P4 o stałej szerokości 44 px; P0 wypełnione na czerwono. |
| `StatsStrip` | Liczniki aktywnych zadań: Plan, In Progress, Pilne (P0 albo po terminie, bez Done). Kafelek Pilne włącza filtr. |
| `SyncIndicator` | Ikona chmury w nagłówku: kręci się przy synchronizacji, ma plakietkę z liczbą oczekujących (do 99+), kolor offline przy braku sieci, zieleń po udanej synchronizacji. Kliknięcie uruchamia `syncNow`. |
| `CategoryDialog` | Dialog nowej lub edytowanej kategorii: nazwa do 40 znaków, 10 ikon, 8 kolorów (w tym domyślny). Obsługuje konflikt z tłem jak Szczegóły. |
| `CategoryFilter` | Rząd pigułek: „Wszystkie”, kategorie, „Bez kategorii”. |
| `CategoryTag` | Ikona i nazwa kategorii na karcie. |
| `ColumnSwitcher` | Przełącznik kolumn na telefonie z licznikami; każdy segment przyjmuje upuszczoną kartę. |
| `EmptyColumn` | Komunikat pustej kolumny w przerywanej ramce. W kolumnie In Progress przy włączonym filtrze Pilne pokazuje żartobliwy tekst. |
| `GlowFab` | Pomarańczowy przycisk „Nowe zadanie”. |
| `ScreenHeader` | Tytuł ekranu, akcje i `SyncIndicator`, w `SafeArea`. |

#### Motyw wizualny (`theme.dart`)

Kierunek „Bento Grid Dark”: ciemne tło z siatką kropek co 24 px i treść w zaokrąglonych kafelkach (promień 16) z gradientem i cienką ramką. Jedynym jaskrawym kolorem jest neonowy pomarańcz. Oznacza aktywne elementy i akcje.

| Token | Kolor | Użycie |
|---|---|---|
| `voidBg` | `#090A0F` | tło |
| `cardTop` / `cardBottom` | `#171A23` / `#11131A` | gradient kart i kafelków |
| `rule` | `#252936` | ramki |
| `track` | `#1E2230` | tła pasków i pigułek |
| `ink` / `muted` | `#E6E8EE` / `#8A90A2` | tekst główny i pomocniczy |
| `neon` | `#FF5A1F` | akcent, aktywne elementy |
| `flameA` / `flameB` | `#FF4D00` / `#FF8A00` | gradient FAB i paska postępu |
| `alert` / `danger` | `#FF4D2E` / `#FF3B30` | po terminie, P0, usuwanie |
| `ok` | `#4FC3A1` | Done, udana synchronizacja |
| `offline` | `#A35B57` | brak połączenia |
| `cool` | `#6FB7C9` | P1 |

Priorytety: P0 czerwony („pilne”), P1 `cool` („zwykłe”), P2 `#8FA3B8`, P3 `muted`, P4 `#5E6475`.

Kategorie mają własny kolor albo kolor ikony, np. praca `#5B8CFF`, dom `#E8A66A`, zakupy `#3DD6D0`. Funkcja `categoryColor(hex, icon)` daje ten sam kolor na każdym urządzeniu.

Liczby i daty są pisane fontem monospace (Consolas, z zapasowym Cascadia Mono) z cyframi o stałej szerokości.

---

## 4. Serwisowanie i diagnostyka (runbook)

### 4.1 Testy

Testy żywego API zapisują dane na serwerze, pod który są skierowane. Uruchamiaj je wyłącznie na lokalnym, deweloperskim Dockerze, nigdy na serwerze produkcyjnym. Adres ustawia zmienna `API_URL` (domyślnie `http://localhost:8000`). Po testach wyczyść dane: `docker compose down -v`, potem `docker compose up -d`.

Backend: 24 funkcje testowe, 43 przypadki po parametryzacji.

```
docker compose up -d --build --wait
server\.venv\Scripts\python -m pip install -r server\requirements-dev.txt
server\.venv\Scripts\python -m pytest server\tests -q
```

| Plik | Co sprawdza |
|---|---|
| `server/tests/test_api.py` | `/health` i `db_epoch`; CRUD zadań i kategorii z kodami 201/404/409; walidację (422) tytułu, statusu, priorytetu (również `[]`, `{}`, liczby, `null`), postępu i reguły Done; synchronizację z kursorem; konflikty `client_won` i `server_won` dla zadań i kategorii; propagację usunięcia; seed bez duplikatów; czyszczenie kategorii przy `DELETE /categories`; zadanie i kategorię w jednym żądaniu; nieznaną kategorię zamienianą na `null`; mapowanie starych priorytetów; `auto_purge` przyjęte dla starego Done i odrzucone dla zadania ponownie otwartego lub niedawno zmienionego; `full_resync` przy obcej epoce i kursorze większym niż `max_seq`. |

Klient: 49 testów.

```
cd client
dart run build_runner build --delete-conflicting-outputs
flutter analyze
flutter test
```

| Plik | Serwer | Co sprawdza |
|---|---|---|
| `test/data/repository_test.dart` | nie (SQLite w pamięci) | `isDirty`, `version` i `updatedAt` po każdej operacji; sortowanie i licznik oczekujących; seed kategorii; CRUD kategorii; usunięcie kategorii czyszczące zadania; niezmiennik postępu; purge po 72 h i flagę `autoPurge`; konflikty K01 dla zadań i kategorii; `CHECK` w SQLite; walidację; `dispose`; migracje v2→v3 i v4→v5. |
| `test/data/sync_mock_test.dart` | nie (`MockClient`) | Edycję w trakcie żądania HTTP (rekord zostaje dirty z nową treścią); zerowanie dirty po potwierdzeniu; reset po `full_resync` i zmianie adresu; purge po synchronizacji także offline; brak zapisu stanu po `dispose`. |
| `test/data/sync_integration_test.dart` | tak (`API_URL`) | Dwa wirtualne urządzenia na jednym serwerze: praca offline i późniejsza synchronizacja, konflikty LWW w obie strony, propagacja usunięcia, seed na dwóch świeżych bazach, kategoria z zadaniem, usunięcie kategorii. Gdy serwer nie odpowiada w 3 s, testy są pomijane, a nie oblane. |
| `test/data/compare_test.dart` | nie | kolejność `compareTasks`: termin, dzień, priorytet |
| `test/data/config_test.dart` | nie | `parseEnv`: komentarze, puste linie, cudzysłowy, `=` w wartości |
| `test/ui/ui_test.dart` | nie | Widgety: szerokość paska postępu, liczniki i „Pilne”, puste kolumny, szerokość plakietki, ikona chmury w trzech stanach, R1 i R3, filtr „7 dni” na granicach, jedno zadanie po podwójnym kliknięciu „Zapisz”, R3 w Szczegółach, dialog konfliktu K01. |

Ostatni pełny przebieg (8.12.2026): `pytest` 43 passed, `flutter analyze` bez uwag, `flutter test` 49 passed.

### 4.2 Polecenia diagnostyczne serwera

```
docker compose ps                                   # stan i health obu kontenerów
docker compose logs api --tail 100                  # błędy startu, tracebacki 500
curl http://<adres>:8000/health                     # db, db_epoch
curl "http://<adres>:8000/tasks?include_deleted=true"
docker compose exec db psql -U <POSTGRES_USER> <POSTGRES_DB>
```

Przydatne zapytania w `psql`:

```sql
SELECT value FROM server_meta WHERE key = 'db_epoch';
SELECT status, is_deleted, count(*) FROM tasks GROUP BY 1, 2;
SELECT id, title, status, version, seq, updated_at FROM tasks ORDER BY seq DESC LIMIT 20;
```

Kopia zapasowa i odtworzenie:

```
docker compose exec -T db pg_dump -U <POSTGRES_USER> <POSTGRES_DB> > briksban_RRRRMMDD.sql
```

Odtworzenie na nowy, pusty wolumen. Najpierw sama baza, bez kontenera `api`, bo ten przy starcie założyłby tabele i nową epokę:

```
docker compose up -d --wait db
docker compose exec -T db psql -U <POSTGRES_USER> <POSTGRES_DB> < briksban_RRRRMMDD.sql
docker compose up -d --wait
```

Kopia zawiera tabelę `server_meta` z dotychczasowym `db_epoch`. Klienci nie widzą wtedy resetu i działają dalej z kursorem. Jeśli kopia jest starsza niż kursory klientów, serwer wykryje `since > max_seq` i wymusi pełną synchronizację.

### 4.3 Diagnostyka klienta

Stan synchronizacji pokazuje kafelek Synchronizacja w Ustawieniach i ikona chmury w nagłówku. Lokalną bazę można obejrzeć dowolnym narzędziem SQLite:
- Windows: `%USERPROFILE%\Documents\briksban.sqlite`;
- Android: tylko przez `adb` na buildzie debug.

Pełny reset danych urządzenia:
- Windows: zamknij aplikację i usuń `%USERPROFILE%\Documents\briksban.sqlite`;
- Android: `adb shell pm clear pl.briksban.briksban`.

Po starcie aplikacja ma 3 kategorie startowe i pobiera wszystko z serwera.

### 4.4 Najczęstsze problemy

Ikona chmury jest w kolorze offline, a Ustawienia pokazują „Brak połączenia z serwerem”. Aplikacja działa dalej: zmiany zapisują się lokalnie, a licznik oczekujących rośnie. Co sprawdzić:
- czy Tailscale na urządzeniu jest połączony;
- czy na VM działa `docker compose ps` i czy `curl http://<IP_TAILSCALE>:8000/health` odpowiada;
- czy adres w `client/.env` zgadza się z `API_BIND_IP` na serwerze.

Po odzyskaniu połączenia zmiany wyślą się same w ciągu 30 sekund albo od razu po „Synchronizuj teraz”.

Faza „Błąd” z komunikatem `Serwer odpowiedział 422`: serwer odrzucił któryś rekord, a z nim całe żądanie. Lokalna walidacja i `CHECK` w SQLite praktycznie to wykluczają, ale może się to zdarzyć np. po ręcznej zmianie bazy. Szczegóły są w `docker compose logs api`. Komunikat w aplikacji podaje tylko kod. Najprościej znaleźć zły rekord w lokalnym pliku SQLite wśród rekordów z `is_dirty = 1`.

Faza „Błąd” z kodem 500 albo 503: problem po stronie serwera, najczęściej z bazą. Sprawdź `docker compose logs db api`.

Konflikty. Licznik „Konflikty w ostatniej synchronizacji” rośnie, gdy dwa urządzenia zmieniły ten sam rekord między synchronizacjami. Wygrywa zmiana z późniejszym `updated_at`, czyli z późniejszym czasem zegara urządzenia. Przegrana wersja nie jest nigdzie zapisywana. Wnioski praktyczne:
- urządzenia powinny mieć czas synchronizowany automatycznie;
- długie edycje offline na dwóch urządzeniach naraz to proszenie się o utratę jednej z nich.

Edycja formularza w trakcie synchronizacji nie jest konfliktem serwerowym. Jeśli w czasie edycji rekord zmienił się w tle, aplikacja pyta przy zapisie (pkt 3.6).

Zadania Done znikają. To zamierzone: po 72 godzinach od ostatniej zmiany zadanie w Done jest automatycznie usuwane (soft delete). Rekord zostaje w bazie z `is_deleted = true` i można go odczytać przez `GET /tasks/{id}` albo `?include_deleted=true`.

Reset bazy serwera (`docker compose down -v`) albo przeniesienie API pod inny adres. Serwer ma wtedy nowy `db_epoch` albo klient widzi zmianę `cursor_url`. Klient pobiera wszystko od zera i odsyła rekordy, których serwer nie ma. Są dwa znane ograniczenia tej ścieżki (opisane w `RAPORT.md` jako N01 i N02):
- zadanie edytowane offline przed resetem może stracić przypisanie do własnej kategorii;
- lokalna zmiana sprzed resetu z przypadkowo tym samym numerem wersji może nadpisać nowszą treść bez konfliktu.

Dlatego w produkcji nie używaj `down -v`. Po świadomym resecie albo przejściu na nowy serwer wyczyść dane klientów (pkt 4.3) i pozwól im pobrać stan z serwera.

Compose nie startuje z komunikatem `set POSTGRES_PASSWORD in .env`: brakuje pliku `.env` obok `docker-compose.yml` albo któregoś klucza `POSTGRES_*`. Skopiuj `.env.example` i uzupełnij.

Zmiana hasła w `.env` nie działa. PostgreSQL ustawia hasło tylko przy pierwszym utworzeniu wolumenu. Na istniejącej bazie zmień je poleceniem i dopiero potem wpisz nowe do `.env`:

```
docker compose exec db psql -U <POSTGRES_USER> -d <POSTGRES_DB> -c "ALTER USER <POSTGRES_USER> PASSWORD '<nowe>'"
```

Potem `docker compose up -d`.

`docker compose up` kończy się błędem `cannot assign requested address`: `API_BIND_IP` wskazuje adres, którego VM w tej chwili nie ma. Zwykle Tailscale jeszcze nie wstał albo zmienił się adres. Sprawdź `tailscale ip -4`. Usługa systemd z rozdziału 5 czeka na Tailscale przed startem kontenerów.

Po restarcie VM API nie działa. `docker-compose.yml` nie ma polityki `restart`, więc kontenery nie startują same. Rozdział 5 zakłada do tego usługę systemd.

Zmiana schematu bazy na serwerze. Migracji nie ma, a `create_all` nie zmienia istniejących tabel. Na produkcji trzeba wykonać `ALTER TABLE` ręcznie, po kopii zapasowej. Lokalnie wystarczy `down -v`.

---

## 5. Wdrożenie od zera na czystym Proxmoxie

Tryb krótki. Placeholdery w `<...>`. Komendy na VM jako zwykły user z sudo, chyba że jest `#`.

### 5.1 Proxmox: VM z Debianem

ISO: Debian 12 netinst (13 też działa, repo Dockera bierze nazwę wersji z systemu). Proxmox GUI → storage `local` → ISO Images → Download from URL. Albo na hoście:

```
cd /var/lib/vz/template/iso
wget https://cdimage.debian.org/<ścieżka>/debian-<wersja>-amd64-netinst.iso
```

VM: 2 vCPU, 2 GB RAM, 20 GB dysk, `vmbr0`. Na hoście:

```
qm create 120 --name briksban --ostype l26 --cpu host --cores 2 --memory 2048 \
  --net0 virtio,bridge=vmbr0 --scsihw virtio-scsi-single \
  --scsi0 local-lvm:20,discard=on,ssd=1 \
  --ide2 local:iso/debian-<wersja>-amd64-netinst.iso,media=cdrom \
  --boot 'order=scsi0;ide2' --agent enabled=1 --onboot 1
qm start 120
```

Konsola VM (noVNC). Instalator:
- hostname `briksban`;
- user `<user>` z hasłem, hasło roota;
- partycje: cały dysk;
- programy: tylko „SSH server” i „standard system utilities”, bez desktopu.

Po instalacji: odłącz ISO, reboot.

```
qm set 120 --ide2 none
```

IP z LAN: `ip -4 a` w konsoli. Dalej po SSH: `ssh <user>@<IP_LAN>`.

### 5.2 Debian: baza

```
su -
apt update && apt full-upgrade -y
apt install -y sudo curl git ca-certificates gnupg ufw qemu-guest-agent openssl
usermod -aG sudo <user>
systemctl enable --now qemu-guest-agent
exit
```

Wyloguj, zaloguj (grupa sudo). Test: `sudo -v`.

Czas z NTP (LWW go potrzebuje): `timedatectl` → `System clock synchronized: yes`. Jak nie:

```
sudo apt install -y systemd-timesyncd && sudo timedatectl set-ntp true
```

### 5.3 Tailscale i zapora

```
curl -fsSL https://tailscale.com/install.sh | sh
sudo tailscale up
```

Otwórz link z konsoli, zaloguj do tailnetu. Potem:

```
tailscale ip -4        # zapisz: <IP_TAILSCALE>, np. 100.x.y.z
```

W panelu Tailscale (Machines → briksban): „Disable key expiry”. Inaczej VM wypadnie z sieci po wygaśnięciu klucza.

ufw: wszystko przychodzące blokuj, wpuść tailnet i SSH z LAN.

```
sudo ufw default deny incoming
sudo ufw default allow outgoing
sudo ufw allow in on tailscale0
sudo ufw allow from <SIEĆ_LAN>/24 to any port 22 proto tcp
sudo ufw enable
sudo ufw status verbose
```

Uwaga: Docker omija ufw dla portów publikowanych. Ochrona API = `API_BIND_IP=<IP_TAILSCALE>` (krok 5.5). Nie zostawiaj `0.0.0.0`.

### 5.4 Docker Engine + Compose

Oficjalne repo:

```
sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL https://download.docker.com/linux/debian/gpg -o /etc/apt/keyrings/docker.asc
sudo chmod a+r /etc/apt/keyrings/docker.asc
echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/debian $(. /etc/os-release && echo "$VERSION_CODENAME") stable" \
  | sudo tee /etc/apt/sources.list.d/docker.list > /dev/null
sudo apt update
sudo apt install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
sudo usermod -aG docker $USER
```

Wyloguj, zaloguj. Test:

```
docker version && docker compose version
docker run --rm hello-world
```

### 5.5 Backend BriksBan

Serwer potrzebuje tylko: `docker-compose.yml`, `.env.example`, `server/` (bez `.venv`, `tests/__pycache__`).

Wariant A, repo w git:

```
sudo mkdir -p /opt/briksban && sudo chown $USER: /opt/briksban
git clone <URL_REPO> /opt/briksban
```

Wariant B, z Windows (PowerShell w katalogu projektu):

```
tar --exclude=server/.venv --exclude=__pycache__ --exclude=.pytest_cache -czf briksban-server.tgz docker-compose.yml .env.example server
scp briksban-server.tgz <user>@<IP_LAN>:/tmp/
```

Na VM:

```
sudo mkdir -p /opt/briksban && sudo chown $USER: /opt/briksban
tar -xzf /tmp/briksban-server.tgz -C /opt/briksban
```

`.env`:

```
cd /opt/briksban
cp .env.example .env
sed -i "s/^POSTGRES_PASSWORD=.*/POSTGRES_PASSWORD=$(openssl rand -hex 16)/" .env
echo "API_BIND_IP=$(tailscale ip -4)" >> .env
chmod 600 .env
cat .env
```

Ma być: `POSTGRES_USER`, `POSTGRES_DB`, `POSTGRES_PASSWORD` (losowe), `API_BIND_IP=100.x.y.z`. `DATABASE_URL` nie wpisuj, Compose składa sam.

Start:

```
docker compose up -d --build --wait
docker compose ps                      # db i api: healthy
docker compose logs api --tail 50
curl http://<IP_TAILSCALE>:8000/health       # {"status":"ok","db":true,"db_epoch":"..."}
curl http://<IP_TAILSCALE>:8000/categories   # Dom, Praca, Zakupy
curl -m 3 http://<IP_LAN>:8000/health        # ma NIE działać (connection refused)
```

Autostart po reboocie (compose nie ma `restart:`, a bind na IP Tailscale wymaga działającego Tailscale):

```
sudo tee /etc/systemd/system/briksban.service > /dev/null <<'EOF'
[Unit]
Description=BriksBan (docker compose)
Requires=docker.service
After=docker.service tailscaled.service network-online.target
Wants=network-online.target

[Service]
Type=oneshot
RemainAfterExit=yes
WorkingDirectory=/opt/briksban
ExecStartPre=/bin/sh -c 'until tailscale ip -4 >/dev/null 2>&1; do sleep 2; done'
ExecStart=/usr/bin/docker compose up -d --wait
ExecStop=/usr/bin/docker compose stop
TimeoutStartSec=300

[Install]
WantedBy=multi-user.target
EOF
sudo systemctl daemon-reload
sudo systemctl enable --now briksban
sudo reboot
```

Po reboocie: `curl http://<IP_TAILSCALE>:8000/health` → ok.

Kopia co noc (cron usera):

```
mkdir -p ~/backup
crontab -e
# dopisz:
0 3 * * * cd /opt/briksban && docker compose exec -T db pg_dump -U kanban kanban | gzip > ~/backup/briksban_$(date +\%F).sql.gz
```

(`kanban` = wartości `POSTGRES_USER` / `POSTGRES_DB` z `.env`.)

Nigdy `docker compose down -v` na produkcji: kasuje dane, nowa epoka, klienci do czyszczenia (pkt 4.4).

### 5.6 Klienci: Windows i Android

Tailscale:
- Windows: instalator z tailscale.com, zaloguj do tego samego tailnetu;
- Android: Tailscale z Google Play, zaloguj, włącz VPN.

Test z PC: `curl http://<IP_TAILSCALE>:8000/health`.

Adres API, `client/.env` na komputerze budującym:

```
API_BASE_URL=http://<IP_TAILSCALE>:8000
API_BASE_URL_ANDROID=http://<IP_TAILSCALE>:8000
```

Zmiana adresu = nowy build (plik idzie do paczki). Alternatywa bez edycji pliku: `--dart-define=API_BASE_URL=http://<IP_TAILSCALE>:8000`.

Build (w `client/`):

```
flutter pub get
dart run build_runner build --delete-conflicting-outputs
flutter build windows --release
flutter build apk --release
```

Wyniki:
- Windows: cały katalog `build\windows\x64\runner\Release\` (exe + dll + `data\`). Kopiuj całość, uruchom `briksban.exe`.
- Android: `build\app\outputs\flutter-apk\app-release.apk`. Instalacja: `adb install -r build\app\outputs\flutter-apk\app-release.apk` albo plik na telefon i zgoda na instalację z nieznanych źródeł. Podpis = debug (do użytku własnego OK, do sklepu nie).

Pierwsze uruchomienie po zmianie serwera: czyste dane, żeby uniknąć N01/N02.
- Windows: zamknij app, usuń `%USERPROFILE%\Documents\briksban.sqlite`.
- Android: `adb shell pm clear pl.briksban.briksban` (albo Ustawienia → Aplikacje → BriksBan → Wyczyść dane).

Weryfikacja na każdym urządzeniu:
1. Ustawienia → „Sprawdź połączenie” → „Serwer odpowiada (N ms)”.
2. „Synchronizuj teraz” → Faza: Zsynchronizowano, Oczekujące zmiany: 0.
3. Kategorie: Dom, Praca, Zakupy (bez duplikatów).
4. Nowe zadanie na PC → na telefonie po max ~30 s (albo „Synchronizuj teraz”).
5. Tryb samolotowy na telefonie → edycja → chmura offline, licznik oczekujących > 0 → wyłącz tryb → licznik 0, zmiana widoczna na PC.
6. Na VM: `curl http://<IP_TAILSCALE>:8000/tasks` → nowe zadania są.

Android release + HTTP: na emulatorze w trybie debug HTTP działało. Wersji release na fizycznym telefonie nie testowano. Jeśli synchronizacja nie działa mimo działającego `/health` w przeglądarce telefonu, sprawdź `adb logcat` pod kątem blokady ruchu cleartext.
