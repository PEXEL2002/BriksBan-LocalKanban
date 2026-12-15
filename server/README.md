# BriksBan Server

FastAPI backend with PostgreSQL. It holds the shared state of tasks and categories and syncs devices through `POST /sync`.

Python 3.13, FastAPI, SQLAlchemy 2.0 (psycopg 3), Pydantic v2.

Back to the [root README](../README.md).

## Preview

![Swagger UI](../docs/images/server-swagger.png)
*Capture: the OpenAPI page at `http://localhost:8000/docs`.*

## Key Components

| File | Role |
|---|---|
| `app/main.py` | startup (tables, category seed, database epoch) and endpoints |
| `app/models.py` | tables `tasks`, `categories`, `server_meta`, sequence `task_seq` |
| `app/schemas.py` | input validation and response format |
| `app/sync.py` | `apply_change`: versions, last-write-wins conflicts, auto-purge protection |
| `app/db.py` | connection (`DATABASE_URL`) and write lock |
| `tests/test_api.py` | tests against a running API |

## Endpoints

`GET /health`, `POST /sync` (used by the app), and CRUD on `/tasks` and `/categories` (diagnostics and tests). Deletion is soft (`is_deleted`). The full contract is in `DOKUMENTACJA_SERWISOWA.md`, chapter 2 (Polish).

## Local Setup and Testing

Normally through Docker Compose from the repo root (`docker compose up -d --build`). Compose builds `DATABASE_URL` from the `POSTGRES_*` variables in the root `.env`.

Without Docker:

```bash
python -m venv .venv
.venv/Scripts/pip install -r requirements.txt -r requirements-dev.txt   # Linux/macOS: .venv/bin/pip
export DATABASE_URL=postgresql+psycopg://<user>:<password>@localhost:5432/<db>   # Windows: set
.venv/Scripts/uvicorn app.main:app --port 8000
```

The server will not start without `DATABASE_URL`.

Tests:

```bash
.venv/Scripts/python -m pytest tests -q
```

The API address comes from `API_URL` (default `http://localhost:8000`). Tests leave data in the database, so never run them against production.

The schema is not migrated by Alembic: `create_all` does not alter existing tables. Locally, a schema change means `docker compose down -v`.
