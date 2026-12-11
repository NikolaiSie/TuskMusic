"""The privacy policy and the support page: public, plain pages App Store Connect links to.

They are pages for people, not part of the API, so they stay out of docs/openapi.json. The
contact address comes from settings, so it is set once at deploy time and lives in no file.
"""

from pathlib import Path

from fastapi import APIRouter, Request
from fastapi.responses import HTMLResponse
from fastapi.templating import Jinja2Templates

from app.config import settings

router = APIRouter(include_in_schema=False)
templates = Jinja2Templates(directory=Path(__file__).resolve().parent.parent / "templates")

# Change this whenever privacy.html says something new about what happens to people's data.
POLICY_UPDATED = "December 11, 2026"


def _page(request: Request, name: str) -> HTMLResponse:
    return templates.TemplateResponse(
        request,
        name,
        {"contact": settings.contact_email or None, "updated": POLICY_UPDATED},
    )


@router.get("/privacy", response_class=HTMLResponse)
def privacy(request: Request) -> HTMLResponse:
    return _page(request, "privacy.html")


@router.get("/support", response_class=HTMLResponse)
def support(request: Request) -> HTMLResponse:
    return _page(request, "support.html")
