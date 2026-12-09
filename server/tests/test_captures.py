import pytest
from fastapi.testclient import TestClient
from httpx import Response
from sqlalchemy.orm import Session, sessionmaker

from app.models import Capture

AUDIO = {"audio": ("hum.m4a", b"not really audio", "audio/mp4")}


def upload(client: TestClient, owner: str = "mira") -> dict[str, object]:
    response = client.post("/api/captures", files=AUDIO, headers={"X-Owner-Id": owner})
    assert response.status_code == 201
    body: dict[str, object] = response.json()
    return body


def test_an_upload_lands_in_the_inbox(client: TestClient) -> None:
    capture = upload(client)
    assert capture["status"] == "inbox"
    inbox = client.get("/api/captures", headers={"X-Owner-Id": "mira"}).json()
    assert [c["id"] for c in inbox] == [capture["id"]]


def test_the_wire_is_camel_case_for_swift(client: TestClient) -> None:
    capture = upload(client)
    assert {"createdAt", "tempoBpm", "beatOnsets", "notes"} <= capture.keys()


def test_the_recording_is_kept_in_the_database(
    client: TestClient, session_factory: sessionmaker[Session]
) -> None:
    capture = upload(client)
    with session_factory() as session:
        stored = session.get(Capture, capture["id"])
        assert stored is not None
        assert stored.audio == AUDIO["audio"][1]


def test_the_wire_never_carries_the_recording(client: TestClient) -> None:
    assert "audio" not in upload(client)


def test_timestamps_say_they_are_utc(client: TestClient) -> None:
    # The app refuses a date with no timezone, and SQLite returns them without one.
    upload(client)
    inbox = client.get("/api/captures", headers={"X-Owner-Id": "mira"}).json()
    assert inbox[0]["createdAt"].endswith("Z")


def test_keeping_a_capture_moves_it_out_of_the_inbox(client: TestClient) -> None:
    capture = upload(client)
    kept = client.patch(
        f"/api/captures/{capture['id']}", json={"status": "kept"}, headers={"X-Owner-Id": "mira"}
    )
    assert kept.json()["status"] == "kept"
    assert client.get("/api/captures", headers={"X-Owner-Id": "mira"}).json() == []
    archive = client.get("/api/captures?status=kept", headers={"X-Owner-Id": "mira"}).json()
    assert len(archive) == 1


def test_someone_elses_capture_is_not_found(client: TestClient) -> None:
    capture = upload(client, owner="mira")
    assert (
        client.get(f"/api/captures/{capture['id']}", headers={"X-Owner-Id": "jacob"}).status_code
        == 404
    )
    assert client.get("/api/captures", headers={"X-Owner-Id": "jacob"}).json() == []


def test_an_empty_recording_is_refused(client: TestClient) -> None:
    response = client.post("/api/captures", files={"audio": ("hum.m4a", b"", "audio/mp4")})
    assert response.status_code == 422


def test_an_oversized_recording_is_refused(client: TestClient, monkeypatch) -> None:  # type: ignore[no-untyped-def]
    from app.config import settings

    monkeypatch.setattr(settings, "max_upload_bytes", 4)
    response = client.post("/api/captures", files=AUDIO)
    assert response.status_code == 413


def rename(client: TestClient, capture_id: object, body: dict[str, object]) -> Response:
    return client.patch(f"/api/captures/{capture_id}", json=body, headers={"X-Owner-Id": "mira"})


def test_a_new_capture_has_no_name(client: TestClient) -> None:
    assert upload(client, owner="mira")["name"] is None


def test_naming_a_capture_keeps_the_name(client: TestClient) -> None:
    capture = upload(client, owner="mira")
    assert rename(client, capture["id"], {"name": "Chorus idea"}).json()["name"] == "Chorus idea"
    fetched = client.get(f"/api/captures/{capture['id']}", headers={"X-Owner-Id": "mira"})
    assert fetched.json()["name"] == "Chorus idea"


def test_renaming_leaves_the_status_alone_and_moving_leaves_the_name(client: TestClient) -> None:
    capture = upload(client, owner="mira")
    rename(client, capture["id"], {"name": "Chorus idea"})
    kept = rename(client, capture["id"], {"status": "kept"}).json()
    assert kept["name"] == "Chorus idea"
    assert kept["status"] == "kept"


@pytest.mark.parametrize("cleared", [None, "", "   "])
def test_clearing_the_name_goes_back_to_none(client: TestClient, cleared: str | None) -> None:
    capture = upload(client, owner="mira")
    rename(client, capture["id"], {"name": "Chorus idea"})
    assert rename(client, capture["id"], {"name": cleared}).json()["name"] is None


def test_names_are_trimmed(client: TestClient) -> None:
    capture = upload(client, owner="mira")
    assert rename(client, capture["id"], {"name": "  Verse  "}).json()["name"] == "Verse"


def test_a_name_over_100_characters_is_refused(client: TestClient) -> None:
    capture = upload(client, owner="mira")
    assert rename(client, capture["id"], {"name": "x" * 101}).status_code == 422


def test_someone_else_cannot_rename_your_capture(client: TestClient) -> None:
    capture = upload(client, owner="mira")
    response = client.patch(
        f"/api/captures/{capture['id']}", json={"name": "Mine now"}, headers={"X-Owner-Id": "jacob"}
    )
    assert response.status_code == 404
