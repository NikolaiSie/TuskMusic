"""The account: deleting it deletes everything the server holds for that person.

App Review requires that an app which makes accounts lets people delete them from inside the
app (Guideline 5.1.1(v)). The app calls this first, then deletes the Firebase account, so a
failure here never leaves data behind that no account can reach.
"""

from typing import Annotated

from fastapi import APIRouter, Depends, status
from sqlalchemy import delete, select
from sqlalchemy.orm import Session

from app.auth import current_owner
from app.db import get_session
from app.models import Capture, Event, Note

router = APIRouter(prefix="/api/me", tags=["account"])


@router.delete("", status_code=status.HTTP_204_NO_CONTENT)
def delete_account(
    owner: Annotated[str, Depends(current_owner)],
    session: Annotated[Session, Depends(get_session)],
) -> None:
    """Every capture (recording and notes included) and every event of the signed-in person.
    Deleting an account with nothing in it is fine too, so a retry is harmless."""
    theirs = select(Capture.id).where(Capture.owner_id == owner)
    # Notes first, by hand: SQLite on a laptop doesn't enforce the foreign key's cascade.
    session.execute(delete(Note).where(Note.capture_id.in_(theirs)))
    session.execute(delete(Capture).where(Capture.owner_id == owner))
    session.execute(delete(Event).where(Event.owner_id == owner))
    session.commit()
