import pytest
from fastapi.testclient import TestClient
from sqlalchemy import func, select
from sqlalchemy.orm import Session, sessionmaker

from app.config import settings
from app.models import Capture, Event, Note

AUDIO = {"audio": ("hum.m4a", b"not really audio", "audio/mp4")}


def add_everything(client: TestClient, owner: str) -> None:
    """A capture, a note on it, and an event, all belonging to `owner`."""
    headers = {"X-Owner-Id": owner}
    response = client.post("/api/captures", files=AUDIO, headers=headers)
    assert response.status_code == 201
    client.post("/api/events", json={"name": "app_opened"}, headers=headers)


def add_note(session_factory: sessionmaker[Session], owner: str) -> None:
    # The fake audio transcribes to no notes, so give each capture one by hand.
    with session_factory() as session:
        for capture in session.scalars(select(Capture).where(Capture.owner_id == owner)):
            capture.notes.append(
                Note(
                    midi=62,
                    onset_beat=0,
                    duration_beats=1,
                    pitch_confidence=1,
                    timing_confidence=1,
                    alternatives=[],
                )
            )
        session.commit()


def count(session_factory: sessionmaker[Session], owner: str) -> tuple[int, int, int]:
    """(captures, notes, events) the server holds for `owner`."""
    with session_factory() as session:
        theirs = select(Capture.id).where(Capture.owner_id == owner)
        captures = session.scalar(select(func.count()).select_from(theirs.subquery()))
        notes = session.scalar(
            select(func.count()).select_from(Note).where(Note.capture_id.in_(theirs))
        )
        events = session.scalar(
            select(func.count()).select_from(Event).where(Event.owner_id == owner)
        )
    return captures or 0, notes or 0, events or 0


def test_deleting_the_account_deletes_everything_it_had(
    client: TestClient, session_factory: sessionmaker[Session]
) -> None:
    add_everything(client, "mira")
    add_note(session_factory, "mira")
    assert count(session_factory, "mira") == (1, 1, 1)
    response = client.delete("/api/me", headers={"X-Owner-Id": "mira"})
    assert response.status_code == 204
    assert count(session_factory, "mira") == (0, 0, 0)
    with session_factory() as session:
        assert session.scalar(select(func.count()).select_from(Note)) == 0  # no orphans


def test_someone_elses_data_survives(
    client: TestClient, session_factory: sessionmaker[Session]
) -> None:
    add_everything(client, "mira")
    add_everything(client, "jacob")
    add_note(session_factory, "jacob")
    client.delete("/api/me", headers={"X-Owner-Id": "mira"})
    assert count(session_factory, "jacob") == (1, 1, 1)


def test_deleting_an_empty_account_is_fine(client: TestClient) -> None:
    assert client.delete("/api/me", headers={"X-Owner-Id": "nobody"}).status_code == 204


def test_deleting_needs_a_sign_in(client: TestClient, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr(settings, "firebase_project_id", "tusk-music")
    assert client.delete("/api/me").status_code == 401
