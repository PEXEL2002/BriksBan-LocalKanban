# BriksBan

![Flutter](https://img.shields.io/badge/Flutter-Windows%20%7C%20Android-02569B?logo=flutter&logoColor=white)
![FastAPI](https://img.shields.io/badge/FastAPI-0.115-009688?logo=fastapi&logoColor=white)
![PostgreSQL](https://img.shields.io/badge/PostgreSQL-17-4169E1?logo=postgresql&logoColor=white)
![Docker](https://img.shields.io/badge/Docker-Compose-2496ED?logo=docker&logoColor=white)
![Status](https://img.shields.io/badge/status-active-brightgreen)

A single-user Kanban board (Plan, In Progress, Done) that works offline on Windows and Android and syncs through your own server inside a private Tailscale network.

Each device keeps a full copy of the data in a local SQLite database. A background service pushes local changes to a FastAPI + PostgreSQL backend and pulls changes made on other devices. Conflicts are resolved with last write wins.

## Key Features

- Three-column Kanban board plus a flat list view, with a task detail screen.
- Full offline use: the UI reads and writes only the local database.
- Background sync every 30 s and 2 s after each local change, with a sync status indicator.
- Priorities P0 to P4, due dates, and a 0 to 100% progress slider.
- Categories with icons and colors, and a category filter.
- "Urgent" counter and filter (unfinished tasks with P0 priority or an overdue date).
- Soft deletes (tombstones), so deletions propagate between devices.
- Conflict handling by last write wins, with per-record versions and a server database epoch to detect a reset server.

## UI & Visual Showcase

> Screenshots are placeholders. Drop the files into [`docs/images/`](./docs/images/) using the names below.

![Board view](./docs/images/board-view.png)
*Capture: the Board screen with the three columns, the stats strip and a few tasks of different priorities.*

![List view](./docs/images/list-view.png)
*Capture: the List screen with the category filter visible.*

![Task details](./docs/images/task-detail.png)
*Capture: the task detail screen with the progress slider and priority badge.*

![Settings](./docs/images/settings.png)
*Capture: the Settings screen.*

## Architecture & Modules Overview

```
UI -> TaskRepository -> SQLite (Drift) <-> SyncService -> ApiClient <-> FastAPI <-> PostgreSQL
```

| Module | Role | Docs |
|---|---|---|
| [`client/`](./client) | Flutter app (Windows, Android): UI, local database, sync service | [client/README.md](./client/README.md) |
| [`server/`](./server) | FastAPI backend with PostgreSQL: shared state, `POST /sync`, CRUD | [server/README.md](./server/README.md) |
| `docker-compose.yml` | PostgreSQL 17 and the API in containers | |

There are no user accounts and no TLS. Access control is the private network: the API binds only to the address in `API_BIND_IP` (default `127.0.0.1`).

![Architecture diagram](./docs/images/architecture.png)
*Capture: a diagram of device (UI, repository, SQLite, SyncService) talking to the server (FastAPI, PostgreSQL) over Tailscale.*

Further reading (written in Polish): [`DOKUMENTACJA_SERWISOWA.md`](./DOKUMENTACJA_SERWISOWA.md) (architecture, API contract, runbook, Proxmox deployment) and [`PLAN.md`](./PLAN.md) (contract and stage history).

## Tech Stack

| Layer | Technology |
|---|---|
| Client | Flutter / Dart 3.x, Drift (SQLite), `http`, `intl`, `uuid`, `material_ui` |
| Server | Python 3.13, FastAPI, SQLAlchemy 2.0 (psycopg 3), Pydantic v2, Uvicorn |
| Database | PostgreSQL 17 |
| Infra | Docker Compose, Tailscale |

## Getting Started

### Prerequisites

- Docker with Compose
- Flutter SDK (Dart ^3.14.2); on Windows, Developer Mode enabled
- Python 3.13 (only to run backend tests or the server outside Docker)

### Install and run

```bash
git clone <repository-url>
cd BriksBan

# Server
cp .env.example .env            # Windows: copy .env.example .env
docker compose up -d --build --wait
curl http://localhost:8000/health

# Client
cd client
cp .env.example .env            # Windows: copy .env.example .env
flutter pub get
dart run build_runner build --delete-conflicting-outputs
flutter run -d windows          # or an Android emulator, e.g. -d emulator-5554
```

### Environment variables

Root `.env` (Docker Compose):

| Variable | Meaning |
|---|---|
| `POSTGRES_USER` | PostgreSQL user created on first start |
| `POSTGRES_DB` | Database name |
| `POSTGRES_PASSWORD` | Database password; use a long random value |
| `API_BIND_IP` | Optional. Host address the API listens on. Default `127.0.0.1`; set your Tailscale IP to expose it in the tailnet |

`client/.env` (bundled into the app, so changing it needs a rebuild):

| Variable | Meaning |
|---|---|
| `API_BASE_URL` | API address for Windows (and Android if the next key is missing) |
| `API_BASE_URL_ANDROID` | API address for Android, e.g. `http://10.0.2.2:8000` for the emulator |

`--dart-define=API_BASE_URL=...` takes precedence over `.env`.

### Tests

```bash
python -m pytest server/tests -q      # needs a running API; writes data to it
cd client && flutter analyze && flutter test
```

Backend tests write to the server they test. Run them only against a local instance, then reset it with `docker compose down -v`.

## Project Structure

```
BriksBan/
├── client/                 Flutter app
│   ├── lib/data/           Drift database, repository, sync service, API client
│   ├── lib/ui/             screens, theme, widgets
│   └── test/               data and widget tests
├── server/                 FastAPI backend
│   ├── app/                main, models, schemas, sync, db
│   └── tests/              API tests
├── docs/images/            README screenshots and diagrams
├── docker-compose.yml      PostgreSQL + API
├── .env.example            server configuration template
├── DOKUMENTACJA_SERWISOWA.md
└── PLAN.md
```

## License

Released under the MIT License. A `LICENSE` file has not been added yet; add one before publishing.
