from pathlib import Path

import pytest
from fastapi.testclient import TestClient
from sqlalchemy.orm import Session, sessionmaker

from app.config import settings
from app.models import EvalRun


def test_the_page_renders_empty(client: TestClient) -> None:
    page = client.get("/analytics")
    assert page.status_code == 200
    assert "No captures yet." in page.text


def test_the_summary_counts_what_happened(client: TestClient) -> None:
    client.post("/api/captures", files={"audio": ("a.m4a", b"x", "audio/mp4")})
    client.post("/api/events", json={"name": "capture_started"})
    client.post("/api/events", json={"name": "capture_started"})
    summary = client.get("/api/analytics/summary").json()
    assert summary["captures"] == 1
    assert summary["eventsByName"] == {"capture_started": 2}
    assert sum(summary["capturesByDay"].values()) == 1


def test_the_page_shows_the_latest_eval(
    client: TestClient, session_factory: sessionmaker[Session]
) -> None:
    with session_factory() as session:
        session.add(EvalRun(commit="abc12345", fragments=30, note_accuracy=0.5))
        session.commit()
    page = client.get("/analytics").text
    assert "50%" in page and "abc12345" in page


def test_the_page_lists_the_fragments_and_which_have_truth(
    client: TestClient, tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    folder = tmp_path / "fragments"
    folder.mkdir()
    for name in ("001-ode-to-joy", "002-twinkle", "003-broken"):
        (folder / f"{name}.m4a").write_bytes(b"x")
    (folder / "001-ode-to-joy.json").write_text('{"notes": [{"midi": 64, "onsetBeat": 4}]}')
    (folder / "003-broken.json").write_text("not json")
    monkeypatch.setattr(settings, "eval_dir", tmp_path)

    page = client.get("/analytics").text
    assert "2 of 3 have a truth file" in page
    assert "001-ode-to-joy" in page and "1 note</td>" in page
    assert "002-twinkle" in page and "No truth file yet" in page
    assert "Truth file can't be read" in page


def test_a_new_truth_file_shows_without_a_restart(
    client: TestClient, tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    folder = tmp_path / "fragments"
    folder.mkdir()
    (folder / "001-ode-to-joy.m4a").write_bytes(b"x")
    monkeypatch.setattr(settings, "eval_dir", tmp_path)
    assert "0 of 1 have a truth file" in client.get("/analytics").text

    (folder / "001-ode-to-joy.json").write_text('{"notes": [{"midi": 64, "onsetBeat": 4}]}')
    assert "1 of 1 have a truth file" in client.get("/analytics").text


def test_the_page_says_when_there_are_no_fragments(
    client: TestClient, tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr(settings, "eval_dir", tmp_path / "missing")
    assert "No fragments on this server." in client.get("/analytics").text


def test_with_a_password_set_the_page_and_summary_need_it(
    client: TestClient, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr(settings, "analytics_password", "hum-along")
    for path in ("/analytics", "/api/analytics/summary"):
        refused = client.get(path)
        assert refused.status_code == 401
        assert refused.headers["www-authenticate"].startswith("Basic")
        assert client.get(path, auth=("anyone", "wrong")).status_code == 401
        assert client.get(path, auth=("anyone", "hum-along")).status_code == 200
        assert client.get(path, auth=("", "hum-along")).status_code == 200


def test_deployed_without_a_password_nobody_gets_in(
    client: TestClient, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr(settings, "firebase_project_id", "elephant-test")
    monkeypatch.setattr(settings, "analytics_password", None)
    for path in ("/analytics", "/api/analytics/summary"):
        assert client.get(path).status_code == 503
        assert client.get(path, auth=("anyone", "")).status_code == 503
