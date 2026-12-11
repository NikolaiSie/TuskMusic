"""Audio in, notes out.

The interface is fixed so the API, the eval and the app all build against it. The
steps live in their own modules: `audio` decodes, `snaps` finds the count-in and fits
a beat through it, `pitch` tracks the hum and cuts it into notes. This file turns
seconds into beats and scores how sure each note is.
"""

from dataclasses import dataclass, field, replace
from pathlib import Path

from app.transcribe import audio as audio_
from app.transcribe import key as key_
from app.transcribe import pitch, snaps

GRID = 0.25  # beats: onsets are judged against the nearest sixteenth
LEAN = 0.25  # semitones off center: past this, the neighbor on that side is a real candidate
MAX_ALTERNATIVES = 2
# Semitones: a note outside the key, sung at least this far toward a neighbor in the key, is
# taken to be that neighbor. Chosen on the odd-numbered eval fragments only (eval/score.py).
KEY_LEAN = 0.1


@dataclass(frozen=True)
class TranscribedNote:
    midi: int
    onset_beat: float
    duration_beats: float
    pitch_confidence: float
    timing_confidence: float
    alternatives: list[int] = field(default_factory=list)


@dataclass(frozen=True)
class Transcription:
    tempo_bpm: float | None
    beat_onsets: list[float]
    notes: list[TranscribedNote]
    key: str | None = None  # "D minor", or None when the notes don't say (key.py)


def transcribe(audio: Path) -> Transcription:
    """Find the snaps, fit a tempo through them, track the pitch, cut it into notes.

    Beats count from the first snap. With no steady snaps there is no tempo: beats are then
    seconds from the start of the recording, and every note's timing confidence is 0, because
    there is no grid to be sure against.
    """
    samples = audio_.load(audio)
    if samples.size == 0:
        return Transcription(tempo_bpm=None, beat_onsets=[], notes=[])
    track = pitch.track(samples)
    start = pitch.hum_start(track)
    heard = snaps.find_snaps(samples, before=start if start is not None else 0.0)
    grid = snaps.fit_grid(heard)
    raw = pitch.notes(track, after=start if start is not None else 0.0)
    # The key is read from the notes as heard, then the notes are read again in that key. The
    # key reported is the one they were read in.
    key = key_.detect([_score(n, grid) for n in raw])
    if key is not None:
        raw = [_toward_key(n, key_.scale(key)) for n in raw]
    return Transcription(
        tempo_bpm=round(grid.bpm, 1) if grid else None,
        beat_onsets=heard if grid else [],
        notes=[_score(n, grid) for n in raw],
        key=key,
    )


def _toward_key(note: pitch.RawNote, in_key: frozenset[int]) -> pitch.RawNote:
    """A hummed note that rounds to a semitone outside the key, but was sung leaning toward
    its neighbor in the key, is most often that neighbor sung flat or sharp: the eval's
    semitone misses are mostly these. The semitone heard becomes the first alternative."""
    if note.midi % 12 in in_key:
        return note
    step = 1 if note.pitch > note.midi else -1
    neighbor = note.midi + step
    if neighbor % 12 not in in_key or abs(note.pitch - note.midi) < KEY_LEAN:
        return note
    others = [m for m in note.runners_up if m not in (note.midi, neighbor)]
    return replace(note, midi=neighbor, runners_up=[note.midi, *others])


def _score(note: pitch.RawNote, grid: snaps.Grid | None) -> TranscribedNote:
    return TranscribedNote(
        midi=note.midi,
        onset_beat=round(grid.beat(note.start) if grid else note.start, 3),
        duration_beats=round(
            (note.end - note.start) / grid.period if grid else note.end - note.start, 3
        ),
        pitch_confidence=round(_pitch_confidence(note), 3),
        timing_confidence=round(_timing_confidence(note, grid), 3),
        alternatives=_alternatives(note),
    )


def _pitch_confidence(note: pitch.RawNote) -> float:
    """How sure the voicing was, times how close to the middle of the semitone it sat,
    times how steady it held. Vibrato (a quarter semitone either way) costs nothing."""
    centered = 1.0 - 2.0 * abs(note.pitch - note.midi)
    steady = 1.0 - min(1.0, max(0.0, note.wobble - 0.25) / 0.75)
    return _clip(note.voicing * centered * steady)


def _timing_confidence(note: pitch.RawNote, grid: snaps.Grid | None) -> float:
    """1 on a sixteenth, 0 halfway between two; less if the snaps themselves were uneven."""
    if grid is None:
        return 0.0
    beat = grid.beat(note.start)
    off = abs(beat - round(beat / GRID) * GRID) / (GRID / 2)
    return _clip((1.0 - off) * (1.0 - grid.jitter / snaps.MAX_JITTER))


def _alternatives(note: pitch.RawNote) -> list[int]:
    """What else the note might have been, best first, from what was heard: the other
    semitones the voice spent time on, then the neighbor it leaned toward if it sat
    well off center. A note held dead on pitch has none."""
    found = list(note.runners_up)
    lean = note.pitch - note.midi
    neighbor = note.midi + (1 if lean > 0 else -1)
    if abs(lean) >= LEAN and neighbor not in found:
        found.append(neighbor)
    return found[:MAX_ALTERNATIVES]


def _clip(x: float) -> float:
    return min(1.0, max(0.0, x))
