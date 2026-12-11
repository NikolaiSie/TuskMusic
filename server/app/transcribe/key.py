"""Notes in, key out.

The Krumhansl-Kessler method: count how long each pitch class sounds, then find the
key whose profile (how much each scale degree is heard in music in that key)
correlates best with the count. A short line, or one that sounds every pitch alike,
gives no key: too many keys fit it equally. Anything longer gets the best fit, however
weak, so a hum from someone who doesn't know music still lights the circle.
"""

from collections.abc import Sequence
from typing import Protocol

import numpy as np

# How strongly each scale degree, from the tonic up, belongs to a major or minor key
# (Krumhansl and Kessler, 1982).
MAJOR = np.array([6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88])
MINOR = np.array([6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17])

# Spelled as on the Key tab's circle of fifths, so the app can find the key by name.
MAJOR_NAMES = ["C", "D♭", "D", "E♭", "E", "F", "F♯", "G", "A♭", "A", "B♭", "B"]
MINOR_NAMES = ["C", "C♯", "D", "E♭", "E", "F", "F♯", "G", "G♯", "A", "B♭", "B"]
# Every key the circle shows, so a key someone picks by hand is spelled like a detected one.
KEYS = frozenset([f"{n} major" for n in MAJOR_NAMES] + [f"{n} minor" for n in MINOR_NAMES])

# The scale degrees of each mode, in semitones from the tonic: major, and natural minor.
MAJOR_SCALE = (0, 2, 4, 5, 7, 9, 11)
MINOR_SCALE = (0, 2, 3, 5, 7, 8, 10)

MIN_NOTES = 6  # fewer than this is a fragment, not a line
MIN_PITCH_CLASSES = 4  # with three, too many keys fit equally well


class Pitched(Protocol):
    """Anything with a pitch and a length, such as a TranscribedNote."""

    @property
    def midi(self) -> int: ...

    @property
    def duration_beats(self) -> float: ...


def scale(key: str) -> frozenset[int]:
    """The pitch classes (0 = C) of a key as detect() names it, like "D minor"."""
    name, mode = key.split()
    names, steps = (MAJOR_NAMES, MAJOR_SCALE) if mode == "major" else (MINOR_NAMES, MINOR_SCALE)
    tonic = names.index(name)
    return frozenset((tonic + step) % 12 for step in steps)


def detect(notes: Sequence[Pitched]) -> str | None:
    """The key the notes are most likely in, like "D minor", or None if they don't say."""
    if len(notes) < MIN_NOTES:
        return None
    heard = np.zeros(12)
    for note in notes:
        heard[note.midi % 12] += max(note.duration_beats, 0.0)
    if np.count_nonzero(heard) < MIN_PITCH_CLASSES or heard.std() == 0:
        return None  # too few pitches to tell, or every one equally: no key either way

    best: tuple[float, str] | None = None
    for tonic in range(12):
        for profile, names, mode in ((MAJOR, MAJOR_NAMES, "major"), (MINOR, MINOR_NAMES, "minor")):
            fit = float(np.corrcoef(heard, np.roll(profile, tonic))[0, 1])
            if best is None or fit > best[0]:
                best = (fit, f"{names[tonic]} {mode}")
    return best[1] if best else None
