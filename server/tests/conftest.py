"""Every test gets its own empty database, so tests share nothing."""

import os
from collections.abc import Iterator
from pathlib import Path

import pytest
from fastapi.testclient import TestClient
from sqlalchemy.orm import Session, sessionmaker

from app.config import settings
from app.db import Base, get_session, make_engine
from app.main import app


@pytest.fixture(autouse=True)
def no_login_required(monkeypatch: pytest.MonkeyPatch) -> None:
    # A laptop's server/.env may turn login or the analytics password on; the tests that want
    # either turn it on themselves.
    monkeypatch.setattr(settings, "firebase_project_id", None)
    monkeypatch.setattr(settings, "analytics_password", None)


@pytest.fixture
def session_factory(tmp_path: Path) -> Iterator[sessionmaker[Session]]:
    # ELEPHANT_TEST_DATABASE_URL points one CI job at Postgres; everything else uses SQLite.

    url = os.environ.get("ELEPHANT_TEST_DATABASE_URL", f"sqlite:///{tmp_path / 'test.db'}")
    engine = make_engine(url)
    Base.metadata.drop_all(engine)
    Base.metadata.create_all(engine)
    yield sessionmaker(bind=engine, autoflush=False, expire_on_commit=False)
    Base.metadata.drop_all(engine)
    engine.dispose()


@pytest.fixture
def client(session_factory: sessionmaker[Session]) -> Iterator[TestClient]:
    def override() -> Iterator[Session]:
        with session_factory() as session:
            yield session

    app.dependency_overrides[get_session] = override
    with TestClient(app) as c:
        yield c
    app.dependency_overrides.clear()
