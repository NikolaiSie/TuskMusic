"""The FastAPI app. Run it with `make server` from the repo root."""

from fastapi import FastAPI

from app.routes import account, analytics, captures, events, health, legal

app = FastAPI(title="Elephant", version="0.1.0")
app.include_router(health.router)
app.include_router(captures.router)
app.include_router(events.router)
app.include_router(analytics.router)
app.include_router(account.router)
app.include_router(legal.router)
