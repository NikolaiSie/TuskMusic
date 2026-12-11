"""What goes over the wire. JSON keys are camelCase so the Swift side decodes them as-is."""

from datetime import UTC, datetime
from typing import Annotated

from pydantic import AfterValidator, BaseModel, ConfigDict, Field
from pydantic.alias_generators import to_camel

from app.models import CaptureStatus
from app.transcribe.key import KEYS


def _utc(value: datetime) -> datetime:
    """SQLite returns timestamps with no timezone. Every one of them was stored as UTC."""
    return value if value.tzinfo else value.replace(tzinfo=UTC)


class Wire(BaseModel):
    model_config = ConfigDict(alias_generator=to_camel, populate_by_name=True, from_attributes=True)


class NoteOut(Wire):
    midi: int = Field(ge=0, le=127)
    onset_beat: float
    duration_beats: float
    pitch_confidence: float = Field(ge=0, le=1)
    timing_confidence: float = Field(ge=0, le=1)
    alternatives: list[int]


class CaptureOut(Wire):
    id: str
    created_at: Annotated[datetime, AfterValidator(_utc)]
    name: str | None
    status: CaptureStatus
    tempo_bpm: float | None
    beat_onsets: list[float]
    key: str | None
    key_corrected: bool
    notes: list[NoteOut]


def _blank_is_none(value: str | None) -> str | None:
    """A name of only spaces is no name, so the capture goes back to showing its date."""
    if value is None:
        return None
    return value.strip() or None


def _on_the_circle(value: str | None) -> str | None:
    """A key picked by hand has to be one the Key tab can light, spelled as it spells it."""
    if value is not None and value not in KEYS:
        raise ValueError("not a key on the circle of fifths, like 'D minor' or 'F♯ major'")
    return value


class CaptureUpdate(Wire):
    """Send only what changes. Sending `name: null` (or blank) clears the name, and
    `key: null` says the capture has no key. A key sent here replaces the detected one
    and marks it as corrected."""

    status: CaptureStatus | None = None
    name: Annotated[str | None, Field(max_length=100), AfterValidator(_blank_is_none)] = None
    key: Annotated[str | None, AfterValidator(_on_the_circle)] = None


class EventIn(Wire):
    name: str = Field(min_length=1, max_length=64, pattern=r"^[a-z][a-z0-9_]*$")
    properties: dict[str, str | int | float | bool] = Field(default_factory=dict)


class AnalyticsSummary(Wire):
    captures: int
    events_by_name: dict[str, int]
    captures_by_day: dict[str, int]
    mean_pitch_confidence: float | None
    latest_note_accuracy: float | None
