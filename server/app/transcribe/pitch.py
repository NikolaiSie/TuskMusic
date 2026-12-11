"""Track the hummed pitch and cut it into notes.

pYIN gives a fundamental and a voicing probability every frame. A note is a run of
sounding frames at one semitone. Runs break where the voice stops, where the level dips
and comes back (a repeated note, "mm-mm"), or where the pitch settles on a new
semitone. Short wobbles in between, like a slide from one note to the next, are folded
into the note they belong to.
"""

from dataclasses import dataclass, replace

import librosa
import numpy as np
import numpy.typing as npt

from app.transcribe.audio import SAMPLE_RATE, Samples
from app.transcribe.snaps import HOP

FMIN, FMAX = 65.0, 1050.0  # Hz, C2 to C6: a low hum to a high one
FRAME = 2048
MIN_NOTE = 0.07  # seconds; anything shorter is a glitch or a slide
QUIET_DB = -35.0  # below the loudest frame, a frame is silence
FLOOR_DB = -50.0  # below full scale, a frame is silence however loud the rest of the take is
MIN_VOICING = 0.02  # pYIN gives 0.01 to a frame with no pitch in it at all; a note needs more
PASSING = 0.11  # seconds: shorter than this next to a real note is a scoop or a sag
TOUCHING = 0.05  # seconds: two notes this close run into each other
STEP = 0.6  # semitones: the voice has to move this far from a note to begin another
SETTLED = 0.5  # semitones: and hold within this much of its new pitch
RUNNER_UP_SHARE = 0.1  # of a note's frames: less than this on another semitone is a blip
DIP_DB = 6.0  # a dip this deep between two louder stretches is a new note
DIP_REACH = 8  # frames either side to look for the louder stretches, about 90 ms
EDGE_FRAME = 512  # a short window, about 23 ms, to find where a note really starts and stops
EDGE_DB = 15.0  # a note's edges are where it comes within this much of its loudest

Floats = npt.NDArray[np.float64]


@dataclass(frozen=True)
class Track:
    """Frame by frame: when, what pitch (fractional midi, in the singer's own tuning), how
    sure pYIN is that anything is sung, and how loud."""

    times: Floats
    midi: Floats
    voicing: Floats
    level_db: Floats
    edge_db: Floats  # the level through the short window, for trimming edges
    sounding: npt.NDArray[np.bool_]


@dataclass(frozen=True)
class RawNote:
    start: float  # seconds
    end: float
    midi: int
    pitch: float  # the fractional midi it was actually sung at
    voicing: float  # mean pYIN voicing probability, 0...1
    wobble: float  # standard deviation of the pitch, in semitones
    runners_up: list[int]  # other semitones the voice spent time on in this note, most first


def track(samples: Samples) -> Track:
    f0, voiced, voicing = librosa.pyin(
        samples, fmin=FMIN, fmax=FMAX, sr=SAMPLE_RATE, frame_length=FRAME, hop_length=HOP
    )
    rms = librosa.feature.rms(y=samples, frame_length=FRAME, hop_length=HOP)[0][: f0.size]
    level_db = librosa.amplitude_to_db(rms, ref=np.max)
    # QUIET_DB is measured against the loudest frame, so in a take with no hum in it the
    # room itself is the loudest thing and passes. This floor doesn't move with the take.
    loud = librosa.amplitude_to_db(rms, ref=1.0) > FLOOR_DB
    short = librosa.feature.rms(y=samples, frame_length=EDGE_FRAME, hop_length=HOP)[0]
    edge_db = librosa.amplitude_to_db(short[: f0.size], ref=np.max)
    midi = np.full(f0.shape, np.nan)
    midi[voiced] = librosa.hz_to_midi(f0[voiced])
    if voiced.any():
        # Nobody hums at A = 440. Measure how far this singer sits from it and correct
        # for that, so a hum that is consistently a third of a semitone flat isn't
        # read as half of its notes off by one.
        midi[voiced] -= librosa.pitch_tuning(f0[voiced], resolution=0.01)
        midi[voiced] = _median5(midi[voiced])
    return Track(
        times=librosa.times_like(f0, sr=SAMPLE_RATE, hop_length=HOP),
        midi=midi,
        voicing=np.nan_to_num(voicing),
        level_db=level_db,
        edge_db=edge_db,
        sounding=voiced & loud & (level_db > QUIET_DB),
    )


def hum_start(t: Track) -> float | None:
    """When the first note begins. Noise that pYIN called a pitch doesn't count, or a
    rustle before the count-in would hide the snaps that come after it."""
    found = notes(t)
    return found[0].start if found else None


def notes(t: Track, after: float = 0.0) -> list[RawNote]:
    """The notes hummed from `after` on, with the slides between them folded in."""
    return _fold_passing(_stretches(t, after))


def _fold_passing(found: list[RawNote]) -> list[RawNote]:
    """A voice scoops up into a note and sags off the end of one. Those moments have a
    pitch, but nobody sang them as notes: anything shorter than PASSING joins the note
    it runs into, or the one it trails off, and is dropped if it touches neither."""
    kept: list[RawNote] = []
    carried: float | None = None  # where a scoop began, waiting for its note
    for i, note in enumerate(found):
        start = note.start if carried is None else carried
        carried = None
        if note.end - note.start >= PASSING:
            kept.append(replace(note, start=start))
        elif i + 1 < len(found) and found[i + 1].start - note.end <= TOUCHING:
            carried = start
        elif kept and note.start - kept[-1].end <= TOUCHING:
            kept[-1] = replace(kept[-1], end=note.end)
    return kept


def _stretches(t: Track, after: float) -> list[RawNote]:
    min_frames = max(1, round(MIN_NOTE * SAMPLE_RATE / HOP))
    found: list[RawNote] = []
    for start, end in _runs(t.sounding & (t.times >= after)):
        for a, b in _split_at_dips(t.level_db, start, end):
            for c, d in _split_at_new_pitches(t.midi, a, b, min_frames):
                c, d = _trim(t.edge_db, c, d)
                if d - c < min_frames:
                    continue
                voicing = float(np.mean(t.voicing[c:d]))
                if voicing < MIN_VOICING:
                    continue  # noise: pYIN drew a pitch through it but found none
                pitch = float(np.median(t.midi[c:d]))
                found.append(
                    RawNote(
                        start=float(t.times[c]),
                        end=float(t.times[d - 1]) + HOP / SAMPLE_RATE,
                        midi=round(pitch),
                        pitch=pitch,
                        voicing=voicing,
                        wobble=float(np.std(t.midi[c:d])),
                        runners_up=_runners_up(t.midi[c:d], t.voicing[c:d], round(pitch)),
                    )
                )
    return found


def _runners_up(midi: Floats, voicing: Floats, own: int) -> list[int]:
    """The other semitones the frames of one note landed on, weighted by how sure pYIN
    was of each frame. A scoop up into the note or a sag at its end shows up here."""
    weight: dict[int, float] = {}
    for semitone, sure in zip(np.round(midi).astype(int).tolist(), voicing.tolist(), strict=True):
        weight[semitone] = weight.get(semitone, 0.0) + sure
    enough = RUNNER_UP_SHARE * sum(weight.values())
    others = [s for s in weight if s != own and weight[s] >= enough]
    return sorted(others, key=lambda s: -weight[s])


def _trim(edge_db: Floats, start: int, end: int) -> tuple[int, int]:
    """pYIN's window is 93 ms wide, so it hears a note starting before it does and
    ending after. Pull both edges in to where the short-window level is near the peak."""
    if end <= start:
        return start, end
    floor = edge_db[start:end].max() - EDGE_DB
    while start < end and edge_db[start] < floor:
        start += 1
    while end > start and edge_db[end - 1] < floor:
        end -= 1
    return start, end


def _median5(values: Floats) -> Floats:
    """A five-frame running median: knocks out single-frame octave jumps."""
    padded = np.pad(values, 2, mode="edge")
    return np.median(np.lib.stride_tricks.sliding_window_view(padded, 5), axis=1)


def _runs(mask: npt.NDArray[np.bool_]) -> list[tuple[int, int]]:
    """[start, end) of each stretch of True."""
    edges = np.flatnonzero(np.diff(np.concatenate(([0], mask.astype(np.int8), [0]))))
    return [(int(a), int(b)) for a, b in zip(edges[::2], edges[1::2], strict=True)]


def _split_at_dips(level_db: Floats, start: int, end: int) -> list[tuple[int, int]]:
    cuts: list[int] = []
    for i in range(start + DIP_REACH, end - DIP_REACH):
        here = level_db[i]
        if here > level_db[i - 1] or here > level_db[i + 1]:
            continue
        before = level_db[i - DIP_REACH : i].max()
        after = level_db[i + 1 : i + 1 + DIP_REACH].max()
        deep = before - here >= DIP_DB and after - here >= DIP_DB
        if deep and (not cuts or i - cuts[-1] > DIP_REACH):
            cuts.append(i)
    bounds = [start, *cuts, end]
    return list(zip(bounds[:-1], bounds[1:], strict=True))


def _split_at_new_pitches(
    midi: Floats, start: int, end: int, min_frames: int
) -> list[tuple[int, int]]:
    """Cut one stretch of sound where the voice settles on a new pitch.

    Nobody holds a note dead on a semitone. A voice sitting between C and C sharp crosses
    the line between them over and over, and rounding each frame on its own would write
    that as a run of short notes. So a new note starts only when the pitch has moved
    more than STEP from where the current note has been sitting, and has settled there
    for as long as a note has to last. The slide on the way belongs to the note before.
    """
    pitches = midi[start:end]
    cuts = [0]
    for i in range(min_frames, pitches.size + 1):
        recent = pitches[i - min_frames : i]
        settled = float(np.median(recent))
        if np.abs(recent - settled).max() > SETTLED:
            continue
        begun = i - min_frames
        if begun - cuts[-1] < min_frames:
            continue  # the current note has barely started; let it find its pitch first
        if abs(settled - float(np.median(pitches[cuts[-1] : begun]))) > STEP:
            cuts.append(begun)
    bounds = [*cuts, pitches.size]
    # Two stretches that round to one semitone are one note: the voice drifted, not moved.
    merged: list[list[int]] = []
    for a, b in zip(bounds[:-1], bounds[1:], strict=True):
        semitone = round(float(np.median(pitches[a:b])))
        if merged and merged[-1][0] == semitone:
            merged[-1][2] = b
        else:
            merged.append([semitone, a, b])
    return [(start + a, start + b) for _, a, b in merged]
