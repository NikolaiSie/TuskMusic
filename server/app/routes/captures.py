"""Captures: upload a recording, get the notes back, name it, move it out of the inbox."""

import tempfile
from pathlib import Path
from typing import Annotated

from fastapi import APIRouter, Depends, HTTPException, UploadFile, status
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
def create_capture(audio: UploadFile, owner: Owner, session: DB) -> Capture:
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
