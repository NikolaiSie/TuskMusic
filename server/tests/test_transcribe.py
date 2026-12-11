"""The transcriber, on recordings built here: snaps and hummed notes whose truth we know.

These check the mechanics. Whether it hears real hums is the eval's job (make eval).
"""

import wave
from pathlib import Path

import av
import numpy as np
import pytest

from app.transcribe import Transcription, _alternatives, _toward_key, transcribe
from app.transcribe.audio import SAMPLE_RATE, load
from app.transcribe.pitch import RawNote, _fold_passing, _runners_up, _split_at_new_pitches
from app.transcribe.snaps import fit_grid

BEAT = 0.6  # seconds: 100 bpm
FIRST_SNAP = 0.3
ODE = [64, 64, 65, 67]  # E E F G, one a beat, starting on beat 4


def _snap(rng: np.random.Generator) -> np.ndarray:
    burst = rng.standard_normal(int(0.03 * SAMPLE_RATE))
    burst = np.diff(burst, prepend=0.0)  # tilt the noise bright, like a finger snap
    return 0.8 * burst * np.exp(-np.arange(burst.size) / (0.004 * SAMPLE_RATE))


def _hum(midi: float, seconds: float) -> np.ndarray:
    t = np.arange(int(seconds * SAMPLE_RATE)) / SAMPLE_RATE
    f0 = 440.0 * 2 ** ((midi - 69) / 12)
    tone = sum(a * np.sin(2 * np.pi * f0 * k * t) for k, a in [(1, 1.0), (2, 0.4), (3, 0.15)])
    fade = np.minimum(1.0, np.minimum(t, t[-1] - t) / 0.02)
    return 0.3 * tone * fade


def _recording(
    snaps: int = 4, notes: list[int] = ODE, detune: float = 0.0, seed: int = 0
) -> np.ndarray:
    rng = np.random.default_rng(seed)
    out = np.zeros(int((FIRST_SNAP + (snaps + len(notes) + 1) * BEAT) * SAMPLE_RATE))
    for k in range(snaps):
        at = int((FIRST_SNAP + k * BEAT) * SAMPLE_RATE)
        burst = _snap(rng)
        out[at : at + burst.size] += burst
    for k, midi in enumerate(notes):
        at = int((FIRST_SNAP + (snaps + k) * BEAT) * SAMPLE_RATE)
        tone = _hum(midi + detune, 0.85 * BEAT)
        out[at : at + tone.size] += tone
    return out + 0.001 * rng.standard_normal(out.size)  # a quiet room, not a silent one


def _wav(path: Path, samples: np.ndarray) -> Path:
    with wave.open(str(path), "wb") as f:
        f.setnchannels(1)
        f.setsampwidth(2)
        f.setframerate(SAMPLE_RATE)
        f.writeframes((np.clip(samples, -1, 1) * 32767).astype("<i2").tobytes())
    return path


@pytest.fixture(scope="module")
def ode(tmp_path_factory: pytest.TempPathFactory) -> Transcription:
    return transcribe(_wav(tmp_path_factory.mktemp("ode") / "ode.wav", _recording()))


def test_the_snaps_set_the_tempo(ode: Transcription) -> None:
    assert ode.tempo_bpm == pytest.approx(100, abs=1)
    assert ode.beat_onsets == pytest.approx([FIRST_SNAP + k * BEAT for k in range(4)], abs=0.03)


def test_the_hum_becomes_its_notes(ode: Transcription) -> None:
    assert [n.midi for n in ode.notes] == ODE


def test_beats_count_from_the_first_snap(ode: Transcription) -> None:
    assert [n.onset_beat for n in ode.notes] == pytest.approx([4, 5, 6, 7], abs=0.1)
    assert all(n.duration_beats == pytest.approx(0.85, abs=0.1) for n in ode.notes)


def test_clean_notes_are_confident(ode: Transcription) -> None:
    assert all(n.pitch_confidence > 0.7 for n in ode.notes)
    assert all(n.timing_confidence > 0.6 for n in ode.notes)


def test_a_note_held_on_pitch_has_no_alternatives(ode: Transcription) -> None:
    assert all(n.alternatives == [] for n in ode.notes)


def test_a_note_sung_sharp_offers_the_semitone_above(tmp_path: Path) -> None:
    # Three notes set the singer's tuning; the last sits 0.4 of a semitone above G.
    samples = _recording(notes=[64, 64, 65])
    at = samples.size
    samples = np.concatenate([samples, np.zeros(int(BEAT * SAMPLE_RATE))])
    tone = _hum(67.4, 0.85 * BEAT)
    samples[at : at + tone.size] += tone
    last = transcribe(_wav(tmp_path / "sharp.wav", samples)).notes[-1]
    assert last.midi == 67
    assert last.alternatives == [68]


def test_runners_up_are_the_semitones_the_voice_spent_time_on() -> None:
    # Forty frames on E, eight scooping up from D, two stray frames on F.
    midi = np.array([62.0] * 8 + [64.0] * 40 + [65.0] * 2)
    sure = np.full(midi.size, 0.9)
    assert _runners_up(midi, sure, own=64) == [62]  # two frames of F are a blip
    assert _runners_up(np.full(50, 64.1), sure, own=64) == []


def test_heard_candidates_come_before_the_leaned_neighbor() -> None:
    note = RawNote(start=0, end=0.5, midi=64, pitch=64.3, voicing=0.9, wobble=0.1, runners_up=[62])
    assert _alternatives(note) == [62, 65]
    flat = RawNote(
        start=0, end=0.5, midi=64, pitch=63.7, voicing=0.9, wobble=0.1, runners_up=[63, 62]
    )
    assert _alternatives(flat) == [63, 62]  # the neighbor is already there; two at most


def _sung(pitches: np.ndarray) -> np.ndarray:
    """A hum that follows `pitches`, one fractional midi value per sample."""
    f0 = 440.0 * 2 ** ((pitches - 69) / 12)
    phase = 2 * np.pi * np.cumsum(f0) / SAMPLE_RATE
    t = np.arange(pitches.size) / SAMPLE_RATE
    tone = sum(a * np.sin(k * phase) for k, a in [(1, 1.0), (2, 0.4), (3, 0.15)])
    return 0.3 * tone * np.minimum(1.0, np.minimum(t, t[-1] - t) / 0.02)


def _ode_with(last: np.ndarray, tmp_path: Path) -> Transcription:
    """E E F from the fixture, then `last` on the fourth note's beat."""
    samples = _recording(notes=[64, 64, 65])
    samples = np.concatenate([samples, np.zeros(last.size + SAMPLE_RATE // 2)])
    at = int((FIRST_SNAP + 7 * BEAT) * SAMPLE_RATE)
    samples[at : at + last.size] += last
    return transcribe(_wav(tmp_path / "take.wav", samples))


def test_a_note_that_wavers_across_a_semitone_line_is_one_note(tmp_path: Path) -> None:
    # Held halfway between G and G sharp, drifting a fifth of a semitone either way
    # three times a second. Rounded frame by frame that is G, G sharp, G, G sharp.
    t = np.arange(int(1.2 * SAMPLE_RATE)) / SAMPLE_RATE
    found = _ode_with(_sung(67.5 + 0.2 * np.sin(2 * np.pi * 3 * t)), tmp_path)
    assert len(found.notes) == 4
    assert found.notes[-1].midi in (67, 68)
    assert found.notes[-1].duration_beats == pytest.approx(2, abs=0.2)


def test_a_scoop_into_a_note_is_part_of_the_note(tmp_path: Path) -> None:
    # A twentieth of a second a tone and a half below, then up to G and held.
    pitches = np.full(int(0.6 * SAMPLE_RATE), 67.0)
    pitches[: int(0.05 * SAMPLE_RATE)] = 64.0
    found = _ode_with(_sung(pitches), tmp_path)
    assert [n.midi for n in found.notes] == [64, 64, 65, 67]
    assert found.notes[-1].onset_beat == pytest.approx(7, abs=0.15)


def test_a_new_note_needs_a_move_and_a_settle() -> None:
    wavering = np.tile(np.repeat([60.45, 60.55], 8), 4)
    line = np.concatenate([wavering, np.linspace(60.6, 61.9, 5), np.full(30, 62.0)])
    assert _split_at_new_pitches(line, 0, line.size, min_frames=6) == [(0, 67), (67, 99)]


def _raw(start: float, end: float, midi: int) -> RawNote:
    return RawNote(
        start=start, end=end, midi=midi, pitch=midi, voicing=0.9, wobble=0.1, runners_up=[]
    )


def test_passing_sounds_join_the_note_they_touch() -> None:
    scoop, note, sag = _raw(1.0, 1.08, 62), _raw(1.08, 1.6, 64), _raw(1.6, 1.68, 63)
    stray, later = _raw(2.5, 2.58, 70), _raw(3.0, 3.5, 65)
    folded = _fold_passing([scoop, note, sag, stray, later])
    assert [(n.midi, n.start, n.end) for n in folded] == [(64, 1.0, 1.68), (65, 3.0, 3.5)]


def test_stray_bursts_between_the_snaps_do_not_spoil_the_tempo(tmp_path: Path) -> None:
    # A finger brushes the phone twice during the count-in: bright, but a fifth as loud.
    samples = _recording()
    rng = np.random.default_rng(7)
    for at in (FIRST_SNAP + 0.37, FIRST_SNAP + 1.45):
        burst = 0.2 * _snap(rng)
        start = int(at * SAMPLE_RATE)
        samples[start : start + burst.size] += burst
    found = transcribe(_wav(tmp_path / "brushed.wav", samples))
    assert len(found.beat_onsets) == 4
    assert found.tempo_bpm == pytest.approx(100, abs=1)


def _room(seconds: float = 4.0, seed: int = 1) -> np.ndarray:
    return 0.001 * np.random.default_rng(seed).standard_normal(int(seconds * SAMPLE_RATE))


def test_a_quiet_room_gives_no_notes(tmp_path: Path) -> None:
    found = transcribe(_wav(tmp_path / "room.wav", _room()))
    assert found == Transcription(tempo_bpm=None, beat_onsets=[], notes=[])


def test_a_bump_in_a_quiet_room_gives_no_notes(tmp_path: Path) -> None:
    # Something knocks the phone: louder than the room, but there is no pitch in it.
    samples = _room()
    bump = slice(2 * SAMPLE_RATE, int(2.15 * SAMPLE_RATE))
    samples[bump] *= 20
    assert transcribe(_wav(tmp_path / "bump.wav", samples)).notes == []


def test_a_faint_drone_gives_no_notes(tmp_path: Path) -> None:
    # A fridge two rooms away has a pitch, and with nothing else in the take it is the
    # loudest thing there. It is still far too quiet to be someone humming.
    t = np.arange(4 * SAMPLE_RATE) / SAMPLE_RATE
    drone = 0.002 * np.sin(2 * np.pi * 120 * t) + 0.0005 * np.sin(2 * np.pi * 240 * t)
    assert transcribe(_wav(tmp_path / "drone.wav", drone + _room() / 2)).notes == []


def test_a_quiet_take_still_gets_its_notes(tmp_path: Path) -> None:
    # A tenth of the usual level, about what a phone held at arm's length records.
    found = transcribe(_wav(tmp_path / "quiet.wav", 0.1 * _recording()))
    assert found.tempo_bpm == pytest.approx(100, abs=1)
    assert [n.midi for n in found.notes] == ODE


def test_room_noise_in_a_quiet_take_does_not_hide_the_snaps(tmp_path: Path) -> None:
    # When the hum is quiet, the room is no longer far below it. If a stretch of room
    # noise counted as the start of the hum, the snaps after it would be thrown away.
    samples = np.concatenate([np.zeros(int(1.5 * SAMPLE_RATE)), 0.05 * _recording()])
    samples += _room(samples.size / SAMPLE_RATE, seed=3)
    found = transcribe(_wav(tmp_path / "quiet-room.wav", samples))
    assert len(found.beat_onsets) == 4
    assert found.tempo_bpm == pytest.approx(100, abs=1)
    assert [n.midi for n in found.notes] == ODE
    # The recording starting isn't a snap either, so the hum still begins on beat 4.
    assert [n.onset_beat for n in found.notes] == pytest.approx([4, 5, 6, 7], abs=0.1)


def test_a_flat_singer_still_gets_their_notes(tmp_path: Path) -> None:
    # A third of a semitone flat throughout: rounding alone would get this right, but
    # 0.45 flat would not. The tuning correction is what saves it.
    found = transcribe(_wav(tmp_path / "flat.wav", _recording(detune=-0.45)))
    assert [n.midi for n in found.notes] == [m - 1 for m in ODE] or [
        n.midi for n in found.notes
    ] == ODE
    steps = np.diff([n.midi for n in found.notes]).tolist()
    assert steps == np.diff(ODE).tolist()


def test_no_snaps_means_no_tempo(tmp_path: Path) -> None:
    found = transcribe(_wav(tmp_path / "bare.wav", _recording(snaps=0)))
    assert found.tempo_bpm is None
    assert found.beat_onsets == []
    assert [n.midi for n in found.notes] == ODE
    assert all(n.timing_confidence == 0 for n in found.notes)


def test_it_reads_what_the_phone_sends(tmp_path: Path) -> None:
    # The app records AAC in an .m4a, so the transcriber has to decode one.
    path = tmp_path / "hum.m4a"
    samples = _recording(notes=[60, 67])
    with av.open(str(path), "w") as container:
        stream = container.add_stream("aac", rate=SAMPLE_RATE, layout="mono")
        frame = av.AudioFrame.from_ndarray(
            samples.astype(np.float32).reshape(1, -1), format="flt", layout="mono"
        )
        frame.sample_rate = SAMPLE_RATE
        for packet in [*stream.encode(frame), *stream.encode(None)]:
            container.mux(packet)
    assert load(path).size == pytest.approx(samples.size, rel=0.05)
    assert [n.midi for n in transcribe(path).notes] == [60, 67]


def test_an_unreadable_file_gives_no_notes(tmp_path: Path) -> None:
    empty = tmp_path / "hum.m4a"
    empty.write_bytes(b"")
    garbage = tmp_path / "junk.m4a"
    garbage.write_bytes(b"not audio at all" * 100)
    for path in (empty, garbage):
        assert transcribe(path) == Transcription(tempo_bpm=None, beat_onsets=[], notes=[])


def test_a_missed_snap_leaves_a_hole_not_a_bend() -> None:
    grid = fit_grid([0.0, 0.5, 1.5, 2.0])  # the snap at 1.0 didn't register
    assert grid is not None
    assert grid.bpm == pytest.approx(120)
    assert grid.beat(2.5) == pytest.approx(5)


@pytest.mark.parametrize(
    "snaps",
    [
        [1.0],  # one snap is a click, not a tempo
        [0.0, 0.5, 0.75, 1.5, 1.6],  # uneven
        [0.0, 0.05],  # a flam
        [0.0, 3.0, 6.0],  # slower than 40 bpm
    ],
)
def test_snaps_that_are_not_a_beat_give_no_grid(snaps: list[float]) -> None:
    assert fit_grid(snaps) is None


C_MAJOR = frozenset({0, 2, 4, 5, 7, 9, 11})


def _heard(midi: int, sung: float, runners_up: list[int] | None = None) -> RawNote:
    return RawNote(
        start=0.0,
        end=1.0,
        midi=midi,
        pitch=sung,
        voicing=0.9,
        wobble=0.1,
        runners_up=runners_up or [],
    )


def test_an_out_of_key_note_leaning_into_the_key_is_the_key_note() -> None:
    # Heard as C sharp (61), sung a third of a semitone flat of it: in C major, that's a sharp D.
    moved = _toward_key(_heard(61, 60.7), C_MAJOR)
    assert moved.midi == 60
    assert moved.runners_up == [61]  # what was heard stays on offer


def test_a_note_in_the_key_stays() -> None:
    assert _toward_key(_heard(62, 62.4), C_MAJOR).midi == 62


def test_an_out_of_key_note_sung_dead_on_stays() -> None:
    # A chromatic note sung on pitch is meant.
    assert _toward_key(_heard(61, 61.05), C_MAJOR).midi == 61


def test_an_out_of_key_note_goes_to_the_side_it_leans() -> None:
    # In a major or natural minor key, both neighbors of a note outside it are inside it.
    assert _toward_key(_heard(66, 65.8), C_MAJOR).midi == 65
    assert _toward_key(_heard(66, 66.2), C_MAJOR).midi == 67
    in_d_major = frozenset({2, 4, 6, 7, 9, 11, 1})
    assert _toward_key(_heard(63, 63.3), in_d_major).midi == 64
    assert _toward_key(_heard(5, 4.8), in_d_major).midi == 4
