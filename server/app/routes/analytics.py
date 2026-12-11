"""The analytics page: how the app is used, and how good the transcriber is.

The numbers are computed once, in summarize(), and served twice: as JSON for
anything that wants them and as a page for people. The page draws its bars on
the server, so it needs no chart library and works with JavaScript off.

The page also lists the eval fragments the server can see, and which of them have a truth
file yet. It reads the folder on every request, so a new truth file shows up on the next
deploy with no code change.

Both are behind a password once deployed (analytics_access below), because the numbers are
the team's and the page is on a public address.
"""

import json
import secrets
from collections import Counter
from dataclasses import dataclass
from pathlib import Path
from typing import Annotated

from fastapi import APIRouter, Depends, HTTPException, Request, status
from fastapi.responses import HTMLResponse
from fastapi.security import HTTPBasic, HTTPBasicCredentials
from fastapi.templating import Jinja2Templates
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from app.config import settings
from app.db import get_session
from app.models import Capture, EvalRun, Event, Note
from app.schemas import AnalyticsSummary

basic = HTTPBasic(realm="Elephant analytics", auto_error=False)


def analytics_access(
    credentials: Annotated[HTTPBasicCredentials | None, Depends(basic)],
) -> None:
    """Let in whoever knows the password. Any username will do: there is one password, shared."""
    password = settings.analytics_password
    if not password:
        if settings.firebase_project_id is None:
            return  # a laptop: open, as it always was
        # Deployed without a password: refuse everyone rather than show the numbers to anyone.
        raise HTTPException(status.HTTP_503_SERVICE_UNAVAILABLE, "The analytics page is off.")
    given = credentials.password if credentials else ""
    if not secrets.compare_digest(given.encode(), password.encode()):
        raise HTTPException(
            status.HTTP_401_UNAUTHORIZED,
            "The analytics page needs the team's password.",
            headers={"WWW-Authenticate": 'Basic realm="Elephant analytics"'},
        )


router = APIRouter(tags=["analytics"], dependencies=[Depends(analytics_access)])
templates = Jinja2Templates(directory=Path(__file__).resolve().parent.parent / "templates")

DB = Annotated[Session, Depends(get_session)]


@dataclass(frozen=True)
class Fragment:
    name: str
    has_truth: bool
    # How many notes the truth file says were sung; None without one, or if it can't be read.
    true_notes: int | None


def _true_notes(truth: Path) -> int | None:
    try:
        notes = json.loads(truth.read_text())["notes"]
    except (OSError, ValueError, KeyError, TypeError):
        return None
    return len(notes) if isinstance(notes, list) else None


def fragments(folder: Path) -> list[Fragment]:
    """Every recording in the folder, and what its truth file says, if it has one."""
    listed = []
    for audio in sorted(folder.glob("*.m4a")):
        truth = audio.with_suffix(".json")
        has_truth = truth.is_file()
        listed.append(Fragment(audio.stem, has_truth, _true_notes(truth) if has_truth else None))
    return listed


def summarize(session: Session) -> AnalyticsSummary:
    days = Counter(c.date().isoformat() for c in session.scalars(select(Capture.created_at)))
    events = session.execute(select(Event.name, func.count()).group_by(Event.name)).all()
    latest = session.scalars(select(EvalRun).order_by(EvalRun.at.desc()).limit(1)).first()
    return AnalyticsSummary(
        captures=session.scalar(select(func.count()).select_from(Capture)) or 0,
        events_by_name={name: count for name, count in events},
        captures_by_day=dict(sorted(days.items())),
        mean_pitch_confidence=session.scalar(select(func.avg(Note.pitch_confidence))),
        latest_note_accuracy=latest.note_accuracy if latest else None,
    )


@router.get("/api/analytics/summary", response_model=AnalyticsSummary)
def summary(session: DB) -> AnalyticsSummary:
    return summarize(session)


@router.get("/analytics", response_class=HTMLResponse)
def page(request: Request, session: DB) -> HTMLResponse:
    numbers = summarize(session)
    runs = list(session.scalars(select(EvalRun).order_by(EvalRun.at).limit(30)))
    listed = fragments(settings.eval_dir / "fragments")
    return templates.TemplateResponse(
        request,
        "analytics.html",
        {
            "s": numbers,
            "runs": runs,
            "fragments": listed,
            "with_truth": sum(f.has_truth for f in listed),
            "day_max": max(numbers.captures_by_day.values(), default=0),
            "event_max": max(numbers.events_by_name.values(), default=0),
        },
    )
