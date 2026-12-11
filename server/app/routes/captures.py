"""Captures: upload a recording, get the notes back, name it, move it out of the inbox.

The app transcribes on the phone and backs its captures up here when it is online
(docs/decisions.md). An upload can carry the phone's own id and recording time, so the same
capture has one id everywhere and a retried upload is not a second capture.
"""

import tempfile
import uuid
from datetime import UTC, datetime
from pathlib import Path
from typing import Annotated

from fastapi import APIRouter, Depends, Form, HTTPException, Response, UploadFile, status
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.auth import current_owner
from app.config import settings
from app.db import get_session
from app.models import Capture, CaptureStatus, Note
from app.schemas import CaptureOut, CaptureUpdate
from app.transcribe import transcribe

router = APIRouter(prefix="/api/captures", tags=["captures"])

Owner = Annotated[str, Depends(current_owner)]
DB = Annotated[Session, Depends(get_session)]


@router.post("", status_code=status.HTTP_201_CREATED, response_model=CaptureOut)
def create_capture(
    audio: UploadFile,
    owner: Owner,
    session: DB,
    response: Response,
    capture_id: Annotated[uuid.UUID | None, Form(alias="id")] = None,
    created_at: Annotated[datetime | None, Form(alias="createdAt")] = None,
) -> Capture:
    """Store a recording and transcribe it. With an `id` the phone already gave it, a second
    upload of the same capture returns the first (200) instead of making another."""
    if capture_id is not None:
        existing = session.get(Capture, str(capture_id))
        if existing is not None and existing.owner_id == owner:
            response.status_code = status.HTTP_200_OK
            return existing
        if existing is not None:
            raise HTTPException(status.HTTP_409_CONFLICT, "That id is already in use.")
    data = audio.file.read(settings.max_upload_bytes + 1)
    if not data:
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, "The recording is empty.")
    if len(data) > settings.max_upload_bytes:
        raise HTTPException(status.HTTP_413_CONTENT_TOO_LARGE, "The recording is too long.")

    with tempfile.NamedTemporaryFile(suffix=".m4a") as recording:
        recording.write(data)
        recording.flush()
        result = transcribe(Path(recording.name))
    capture = Capture(
        id=str(capture_id or uuid.uuid4()),
        created_at=_utc(created_at) if created_at else datetime.now(UTC),
        owner_id=owner,
        audio=data,
        tempo_bpm=result.tempo_bpm,
        beat_onsets=result.beat_onsets,
        key=result.key,
        notes=[Note(**vars(n)) for n in result.notes],
    )
    session.add(capture)
    session.commit()
    return capture


@router.get("", response_model=list[CaptureOut])
def list_captures(
    owner: Owner, session: DB, status: CaptureStatus = CaptureStatus.inbox
) -> list[Capture]:
    query = (
        select(Capture)
        .where(Capture.owner_id == owner, Capture.status == status)
        .order_by(Capture.created_at.desc())
    )
    return list(session.scalars(query))


def _utc(moment: datetime) -> datetime:
    """A time with no zone is taken to be UTC, as the app sends them."""
    return moment if moment.tzinfo else moment.replace(tzinfo=UTC)


def _owned(capture_id: str, owner: str, session: Session) -> Capture:
    capture = session.get(Capture, capture_id)
    # Someone else's capture is a 404, not a 403: its existence is not ours to confirm.
    if capture is None or capture.owner_id != owner:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "No such capture.")
    return capture


@router.get("/{capture_id}", response_model=CaptureOut)
def get_capture(capture_id: str, owner: Owner, session: DB) -> Capture:
    return _owned(capture_id, owner, session)


@router.patch("/{capture_id}", response_model=CaptureOut)
def update_capture(capture_id: str, change: CaptureUpdate, owner: Owner, session: DB) -> Capture:
    capture = _owned(capture_id, owner, session)
    if change.status is not None:
        capture.status = change.status
    # Checked by presence, not value: `{"name": null}` clears the name, a missing name keeps it.
    if "name" in change.model_fields_set:
        capture.name = change.name
    if "key" in change.model_fields_set:
        capture.key = change.key
        capture.key_corrected = True
    session.commit()
    return capture
