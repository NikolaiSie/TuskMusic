"""Decode any recording the phone sends (AAC in .m4a, WAV) to one mono float array."""

from pathlib import Path

import av
import numpy as np
import numpy.typing as npt

SAMPLE_RATE = 22050  # Hz. Plenty for a voice, and what librosa's defaults assume.

Samples = npt.NDArray[np.float32]


def load(path: Path) -> Samples:
    """The whole recording as mono samples at SAMPLE_RATE. Empty if it can't be decoded."""
    try:
        with av.open(str(path)) as container:
            if not container.streams.audio:
                return np.zeros(0, np.float32)
            resampler = av.AudioResampler(format="flt", layout="mono", rate=SAMPLE_RATE)
            chunks = [
                out.to_ndarray().reshape(-1)
                for frame in container.decode(container.streams.audio[0])
                for out in resampler.resample(frame)
            ]
            chunks += [out.to_ndarray().reshape(-1) for out in resampler.resample(None)]
    except av.FFmpegError:
        return np.zeros(0, np.float32)
    return np.concatenate(chunks).astype(np.float32) if chunks else np.zeros(0, np.float32)
