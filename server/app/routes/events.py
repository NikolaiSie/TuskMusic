"""Events: the app reports what people do, so the analytics page has something to count."""

from typing import Annotated

from fastapi import APIRouter, Depends, status
from sqlalchemy.orm import Session

from app.auth import current_owner
from app.db import get_session
from app.models import Event
from app.schemas import EventIn

router = APIRouter(prefix="/api/events", tags=["events"])


@router.post("", status_code=status.HTTP_204_NO_CONTENT)
def record_event(
    event: EventIn,
    owner: Annotated[str, Depends(current_owner)],
    session: Annotated[Session, Depends(get_session)],
) -> None:
    session.add(Event(owner_id=owner, name=event.name, properties=event.properties))
    session.commit()
