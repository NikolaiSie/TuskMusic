"""The database connection and the session each request borrows."""

from collections.abc import Iterator
from pathlib import Path

from sqlalchemy import create_engine
from sqlalchemy.orm import DeclarativeBase, Session, sessionmaker

from app.config import settings


class Base(DeclarativeBase):
    pass


def make_engine(url: str):  # type: ignore[no-untyped-def]
    # SQLite refuses a connection shared across threads unless told otherwise,
    # and FastAPI runs sync routes on a thread pool.
    args = {"check_same_thread": False} if url.startswith("sqlite") else {}
    # A fresh clone has no server/var/, and SQLite will not make the folder itself.
    if url.startswith("sqlite:///"):
        Path(url.removeprefix("sqlite:///")).parent.mkdir(parents=True, exist_ok=True)
    # Deployed, Neon closes idle connections and sleeps when unused: test each one before use.
    return create_engine(url, connect_args=args, pool_pre_ping=True)


engine = make_engine(settings.database_url)
SessionLocal = sessionmaker(bind=engine, autoflush=False, expire_on_commit=False)


def get_session() -> Iterator[Session]:
    with SessionLocal() as session:
        yield session
