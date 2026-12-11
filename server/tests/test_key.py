"""The key detector, on hand-written note lists whose key we know.

Real hums are the eval's job (eval/score_key.py); these check the method and its limits.
"""

from pathlib import Path

import pytest
from fastapi.testclient import TestClient
from sqlalchemy.orm import Session, sessionmaker

from app.models import Capture
from app.transcribe import TranscribedNote, Transcription, transcribe
from app.transcribe.key import KEYS, MAJOR_NAMES, detect
from tests.test_captures import rename, upload
from tests.test_transcribe import ODE, _recording, _wav

MAJOR_SCALE = [0, 2, 4, 5, 7, 9, 11, 12]


def line(*midis: int, beats: float = 1.0) -> list[TranscribedNote]:
    return [note(m, beats) for m in midis]


def note(midi: int, beats: float = 1.0) -> TranscribedNote:
    return TranscribedNote(
        midi=midi, onset_beat=0, duration_beats=beats, pitch_confidence=1, timing_confidence=1
    )


def test_a_c_major_scale_is_in_c_major() -> None:
    assert detect(line(*(60 + step for step in MAJOR_SCALE))) == "C major"


@pytest.mark.parametrize("tonic", range(12))
def test_every_major_scale_names_its_own_key(tonic: int) -> None:
    assert (
        detect(line(*(60 + tonic + step for step in MAJOR_SCALE))) == f"{MAJOR_NAMES[tonic]} major"
    )


def test_a_line_that_leans_on_d_and_a_and_c_sharp_is_in_d_minor() -> None:
    # D F A D, C♯ leading back to D, then down through the scale to D.
    assert detect(line(62, 65, 69, 74, 73, 74, 70, 69, 67, 65, 64, 62)) == "D minor"


def test_a_minor_with_its_raised_seventh_is_not_c_major() -> None:
    assert detect(line(69, 72, 76, 69, 71, 68, 69, 64, 69)) == "A minor"


def test_long_notes_count_for_more_than_short_ones() -> None:
    # The same pitches; which triad is held decides between relative major and minor.
    pitches = [57, 60, 64, 67, 69, 71, 72, 76]
    held_c = [note(m, 4.0 if m % 12 in (0, 4, 7) else 0.5) for m in pitches]
    held_a = [note(m, 4.0 if m % 12 in (9, 0, 4) else 0.5) for m in pitches]
    assert detect(held_c) == "C major"
    assert detect(held_a) == "A minor"


def test_too_few_notes_give_no_key() -> None:
    assert detect(line(60, 64, 67, 72, 71)) is None
    assert detect([]) is None


def test_too_few_pitches_give_no_key() -> None:
    assert detect(line(60, 64, 67, 60, 64, 67, 72)) is None


def test_every_pitch_equally_gives_no_key() -> None:
    assert detect(line(*range(60, 72))) is None


def test_a_line_no_key_fits_well_still_gets_the_best_guess() -> None:
    # A real hum from the phone (Nov 25): 13 notes over 8 pitch classes, G minor the best fit
    # at 0.35. A weak guess shows on the circle; nothing would leave the Key tab empty.
    heard = [
        (43, 0.41),
        (49, 0.31),
        (42, 0.28),
        (44, 0.36),
        (43, 0.12),
        (44, 0.10),
        (46, 0.10),
        (49, 0.21),
        (48, 0.08),
        (45, 0.31),
        (41, 0.21),
        (45, 0.25),
        (43, 0.53),
    ]
    assert detect([note(midi, beats) for midi, beats in heard]) == "G minor"
    # The whole-tone scale belongs to no major or minor key, and still gets a guess.
    assert detect(line(60, 62, 64, 66, 68, 70)) is not None


def test_notes_with_no_length_are_not_heard() -> None:
    assert detect(line(60, 62, 64, 65, 67, 69, beats=0)) is None


def test_transcribe_finds_the_key_of_a_hummed_scale(tmp_path: Path) -> None:
    scale = [60 + step for step in MAJOR_SCALE]
    result = transcribe(_wav(tmp_path / "scale.wav", _recording(notes=scale)))
    assert [n.midi for n in result.notes] == scale
    assert result.key == "C major"


def test_transcribe_gives_no_key_for_four_notes(tmp_path: Path) -> None:
    assert transcribe(_wav(tmp_path / "ode.wav", _recording(notes=ODE))).key is None


def test_an_upload_saves_the_key(
    client: TestClient, session_factory: sessionmaker[Session], monkeypatch: pytest.MonkeyPatch
) -> None:
    heard = Transcription(tempo_bpm=100.0, beat_onsets=[0.0], notes=[note(62)], key="D minor")
    monkeypatch.setattr("app.routes.captures.transcribe", lambda _: heard)
    response = client.post("/api/captures", files={"audio": ("hum.m4a", b"hum", "audio/mp4")})
    assert response.status_code == 201
    assert response.json()["key"] == "D minor"
    with session_factory() as session:
        stored = session.get(Capture, response.json()["id"])
        assert stored is not None
        assert stored.key == "D minor"


def test_the_circle_has_twenty_four_keys_and_the_detector_names_only_those() -> None:
    assert len(KEYS) == 24
    for tonic in range(12):
        assert detect(line(*(60 + tonic + step for step in MAJOR_SCALE))) in KEYS
    assert detect(line(62, 65, 69, 74, 73, 74, 70, 69, 67, 65, 64, 62)) in KEYS


def test_correcting_the_key_keeps_it(client: TestClient) -> None:
    capture = upload(client, owner="mira")
    assert rename(client, capture["id"], {"key": "B♭ major"}).json()["key"] == "B♭ major"
    fetched = client.get(f"/api/captures/{capture['id']}", headers={"X-Owner-Id": "mira"})
    assert fetched.json()["key"] == "B♭ major"


def test_a_detected_key_is_not_marked_corrected(client: TestClient) -> None:
    assert upload(client, owner="mira")["keyCorrected"] is False


def test_a_corrected_key_stays_marked_corrected(client: TestClient) -> None:
    # Fetched again, as the app does after a relaunch, so "Set by you" outlasts the session.
    capture = upload(client, owner="mira")
    assert rename(client, capture["id"], {"key": "B♭ major"}).json()["keyCorrected"] is True
    fetched = client.get(f"/api/captures/{capture['id']}", headers={"X-Owner-Id": "mira"})
    assert fetched.json()["keyCorrected"] is True


def test_renaming_does_not_mark_the_key_corrected(client: TestClient) -> None:
    capture = upload(client, owner="mira")
    assert rename(client, capture["id"], {"name": "Verse"}).json()["keyCorrected"] is False


def test_correcting_the_key_leaves_the_name_and_status_alone(client: TestClient) -> None:
    capture = upload(client, owner="mira")
    rename(client, capture["id"], {"name": "Chorus idea", "status": "kept"})
    corrected = rename(client, capture["id"], {"key": "D minor"}).json()
    assert (corrected["name"], corrected["status"]) == ("Chorus idea", "kept")
    renamed = rename(client, capture["id"], {"name": "Verse"}).json()
    assert renamed["key"] == "D minor"


def test_a_key_of_null_says_there_is_none(client: TestClient) -> None:
    capture = upload(client, owner="mira")
    rename(client, capture["id"], {"key": "D minor"})
    cleared = rename(client, capture["id"], {"key": None}).json()
    assert (cleared["key"], cleared["keyCorrected"]) == (None, True)


@pytest.mark.parametrize("wrong", ["H major", "D dorian", "d minor", "C♯ major", "F# major", ""])
def test_a_key_not_on_the_circle_is_refused(client: TestClient, wrong: str) -> None:
    # The app sends the circle's own spelling ("F♯ major"); anything else is a bug to catch.
    capture = upload(client, owner="mira")
    assert rename(client, capture["id"], {"key": wrong}).status_code == 422
    fetched = client.get(f"/api/captures/{capture['id']}", headers={"X-Owner-Id": "mira"})
    assert fetched.json()["keyCorrected"] is False


def test_someone_else_cannot_correct_your_key(client: TestClient) -> None:
    capture = upload(client, owner="mira")
    response = client.patch(
        f"/api/captures/{capture['id']}", json={"key": "C major"}, headers={"X-Owner-Id": "jacob"}
    )
    assert response.status_code == 404


def test_a_scale_names_its_pitch_classes() -> None:
    from app.transcribe.key import scale

    assert scale("C major") == {0, 2, 4, 5, 7, 9, 11}
    assert scale("A minor") == {9, 11, 0, 2, 4, 5, 7}
    assert scale("F♯ minor") == {6, 8, 9, 11, 1, 2, 4}
    assert scale("B♭ major") == {10, 0, 2, 3, 5, 7, 9}
