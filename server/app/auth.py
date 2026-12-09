"""Who is asking.

Deployed, with a Firebase project set, every request needs a valid Firebase ID token and the
owner is the Firebase user ID. On a laptop, with none set, the X-Owner-Id header is trusted.
"""

from functools import lru_cache
from typing import Annotated

import jwt
from fastapi import Header, HTTPException, status

from app.config import settings

DEV_OWNER = "dev"
GOOGLE_KEYS = (
    "https://www.googleapis.com/service_accounts/v1/jwk/securetoken@system.gserviceaccount.com"
)


@lru_cache
def _key_client() -> jwt.PyJWKClient:
    return jwt.PyJWKClient(GOOGLE_KEYS)  # it caches the keys it fetches


def _signing_key(token: str) -> object:
    return _key_client().get_signing_key_from_jwt(token).key


def _verified_user(authorization: str | None, project: str) -> str:
    refused = HTTPException(
        status.HTTP_401_UNAUTHORIZED,
        "Sign in to do that.",
        headers={"WWW-Authenticate": "Bearer"},
    )
    if authorization is None or not authorization.startswith("Bearer "):
        raise refused
    token = authorization.removeprefix("Bearer ")
    try:
        claims = jwt.decode(
            token,
            _signing_key(token),  # type: ignore[arg-type]
            algorithms=["RS256"],
            audience=project,
            issuer=f"https://securetoken.google.com/{project}",
            options={"require": ["exp", "iat", "sub"]},
        )
    except jwt.PyJWTError as error:
        raise refused from error
    user = claims["sub"]
    if not isinstance(user, str) or not user:
        raise refused
    return user


def current_owner(
    authorization: Annotated[str | None, Header()] = None,
    x_owner_id: Annotated[str | None, Header()] = None,
) -> str:
    project = settings.firebase_project_id
    if project is not None:
        return _verified_user(authorization, project)
    return x_owner_id or DEV_OWNER
