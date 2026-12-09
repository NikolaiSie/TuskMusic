"""The tables. Every change gets an Alembic migration (server/migrations/)."""

import enum
import uuid
from datetime import UTC, datetime

from sqlalchemy import (
    JSON,
    Boolean,
    DateTime,
    Enum,
    Float,
    ForeignKey,
    Integer,
    LargeBinary,
    String,
    false,
)
from sqlalchemy.orm import Mapped, deferred, mapped_column, relationship

from app.db import Base


def _now() -> datetime:
    return datetime.now(UTC)


def _id() -> str:
    return str(uuid.uuid4())


class CaptureStatus(enum.StrEnum):
    inbox = "inbox"
    kept = "kept"
    trashed = "trashed"


class Capture(Base):
    """One hummed idea: the recording, the grid fitted through the snaps, the notes."""

    __tablename__ = "captures"

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=_id)
    owner_id: Mapped[str] = mapped_column(String(128), index=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)
    # What the person called it. Null until they name it; the app then shows the date instead.
    name: Mapped[str | None] = mapped_column(String(100))
    # The recording itself. Deferred so listing captures doesn't load every file. Null only
    # for captures made before migration 0002.
    audio: Mapped[bytes | None] = deferred(mapped_column(LargeBinary))
    status: Mapped[CaptureStatus] = mapped_column(
        Enum(CaptureStatus, name="capture_status"), default=CaptureStatus.inbox
    )
    tempo_bpm: Mapped[float | None] = mapped_column(Float)
    beat_onsets: Mapped[list[float]] = mapped_column(JSON, default=list)
    key: Mapped[str | None] = mapped_column(String(16))  # "D minor", from transcribe/key.py
    # True once the person sets the key by hand, so the app shows it as fact, not a best guess.
    key_corrected: Mapped[bool] = mapped_column(Boolean, default=False, server_default=false())

    notes: Mapped[list["Note"]] = relationship(
        back_populates="capture", cascade="all, delete-orphan", order_by="Note.onset_beat"
    )


class Note(Base):
    """One note. Pitch and timing confidence are separate because they fail differently."""

    __tablename__ = "notes"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    capture_id: Mapped[str] = mapped_column(ForeignKey("captures.id", ondelete="CASCADE"))
    midi: Mapped[int] = mapped_column(Integer)  # 62 = D4
    onset_beat: Mapped[float] = mapped_column(Float)
    duration_beats: Mapped[float] = mapped_column(Float)
    pitch_confidence: Mapped[float] = mapped_column(Float)  # 0...1, stability of the fundamental
    timing_confidence: Mapped[float] = mapped_column(Float)  # 0...1, distance from the fitted grid
    alternatives: Mapped[list[int]] = mapped_column(JSON, default=list)  # shown on tap

    capture: Mapped[Capture] = relationship(back_populates="notes")


class Event(Base):
    """Something a person did in the app, counted on /analytics."""

    __tablename__ = "events"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    owner_id: Mapped[str] = mapped_column(String(128), index=True)
    name: Mapped[str] = mapped_column(String(64), index=True)
    at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now, index=True)
    properties: Mapped[dict[str, object]] = mapped_column(JSON, default=dict)


class EvalRun(Base):
    """One scoring of the transcriber against the ground-truth fragments (eval/)."""

    __tablename__ = "eval_runs"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)
    commit: Mapped[str] = mapped_column(String(40))
    fragments: Mapped[int] = mapped_column(Integer)
    note_accuracy: Mapped[float] = mapped_column(Float)  # 0...1, right pitch in the right place
