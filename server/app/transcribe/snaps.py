"""Find the snaps before the hum and fit a steady beat through them.

A snap is a short, bright transient: almost all of its energy is above 2 kHz, where a
hum has very little. The snaps are a count-in, so only the ones before the hum starts
count. Snapping on through the hum is fine; those are ignored.
"""

from dataclasses import dataclass

import librosa
import numpy as np

from app.transcribe.audio import SAMPLE_RATE, Samples

HOP = 256  # samples per analysis frame, about 12 ms
SNAP_FMIN = 2000.0  # Hz. A snap is bright; a hum is not.
SLOWEST_BEAT, FASTEST_BEAT = 1.5, 0.25  # seconds per beat: 40 to 240 bpm
MAX_JITTER = 0.15  # snaps this uneven (rms error, in beats) are not a tempo
FRAME = 512  # samples, about 23 ms: short enough to place a snap
SNAP_SHARE = 0.25  # of the loudest snap's brightness: weaker bursts are not snaps
APART = 12  # frames, about 140 ms: two snaps can't be closer than this
SETTLE = 0.1  # seconds. The recording starting reads as an onset; nobody snaps this soon


@dataclass(frozen=True)
class Grid:
    """The beat the snaps set: beat 0 is the first snap."""

    start: float  # seconds
    period: float  # seconds per beat
    jitter: float  # how far the snaps sat off the fitted line, rms, in beats

    @property
    def bpm(self) -> float:
        return 60.0 / self.period

    def beat(self, seconds: float) -> float:
        return (seconds - self.start) / self.period


def find_snaps(samples: Samples, before: float) -> list[float]:
    """Times, in seconds, of the snaps that come before `before` (the hum's start).

    A snap is a burst of energy above SNAP_FMIN that stands alone. The loudest one sets
    the scale: anything much weaker (a finger brushing the phone, a breath, the room) is
    not one of the count-in, and keeping those is what stops a steady beat from fitting.
    """
    if samples.size < FRAME * 2:
        return []
    spectrum = np.abs(librosa.stft(samples, n_fft=FRAME, hop_length=HOP))
    bright = spectrum[int(SNAP_FMIN * FRAME / SAMPLE_RATE) :].sum(axis=0)
    times = librosa.frames_to_time(np.arange(bright.size), sr=SAMPLE_RATE, hop_length=HOP)
    counted = (times >= SETTLE) & (times < before - 0.05)
    if not counted.any():
        return []
    loud_enough = SNAP_SHARE * float(bright[counted].max())
    found = []
    for i in np.flatnonzero(counted & (bright >= loud_enough)):
        if bright[i] == bright[max(0, i - APART) : i + APART + 1].max():
            found.append(round(float(times[i]), 3))
    return found


def fit_grid(snaps: list[float]) -> Grid | None:
    """A least-squares beat through the snaps, or None if they don't make a steady one.

    A missed snap is fine: each snap is numbered by how many median gaps it sits from
    the first, so a skipped one leaves a hole instead of bending the line.
    """
    if len(snaps) < 2:
        return None
    times = np.asarray(snaps)
    guess = float(np.median(np.diff(times)))
    if not FASTEST_BEAT <= guess <= SLOWEST_BEAT:
        return None
    counts = np.round((times - times[0]) / guess)
    if len(set(counts.tolist())) < len(counts):
        return None  # two snaps on one beat: a flam or an echo, not a count-in
    period, start = np.polyfit(counts, times, 1)
    jitter = float(np.sqrt(np.mean((times - (start + period * counts)) ** 2)) / period)
    if not FASTEST_BEAT <= period <= SLOWEST_BEAT or jitter > MAX_JITTER:
        return None
    return Grid(start=float(start), period=float(period), jitter=jitter)
