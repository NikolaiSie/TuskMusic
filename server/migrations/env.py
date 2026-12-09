"""Alembic reads the database URL and the tables from the app, so they cannot drift."""

from alembic import context
from sqlalchemy import text

from app import models  # noqa: F401  (registers the tables on Base.metadata)
from app.config import settings
from app.db import Base, make_engine

target_metadata = Base.metadata


def run() -> None:
    if context.is_offline_mode():
        context.configure(url=settings.database_url, target_metadata=target_metadata)
        with context.begin_transaction():
            context.run_migrations()
        return
    engine = make_engine(settings.database_url)
    with engine.connect() as connection:
        context.configure(
            connection=connection, target_metadata=target_metadata, render_as_batch=True
        )
        with context.begin_transaction():
            if connection.dialect.name == "postgresql":
                # Every Cloud Run instance migrates as it starts. Two starting together would
                # both try; the second waits here, then finds nothing left to do.
                connection.execute(text("SELECT pg_advisory_xact_lock(4502)"))
            context.run_migrations()


run()
