"""Login: real signatures on tokens built here, so the checks that matter actually run."""

from datetime import UTC, datetime, timedelta

import jwt
import pytest
from cryptography.hazmat.primitives.asymmetric import rsa
from fastapi.testclient import TestClient

from app import auth
from app.config import settings

PROJECT = "elephant-test"
KEY = rsa.generate_private_key(public_exponent=65537, key_size=2048)
OTHER_KEY = rsa.generate_private_key(public_exponent=65537, key_size=2048)
AUDIO = {"audio": ("hum.m4a", b"not really audio", "audio/mp4")}


def token(key: rsa.RSAPrivateKey = KEY, **changes: object) -> str:
    now = datetime.now(UTC)
    claims: dict[str, object] = {
        "sub": "mira-uid",
        "aud": PROJECT,
        "iss": f"https://securetoken.google.com/{PROJECT}",
        "iat": now,
        "exp": now + timedelta(hours=1),
    }
    claims.update(changes)
    return jwt.encode({k: v for k, v in claims.items() if v is not None}, key, algorithm="RS256")


def bearer(value: str) -> dict[str, str]:
    return {"Authorization": f"Bearer {value}"}


@pytest.fixture
def signed_in(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr(settings, "firebase_project_id", PROJECT)
    monkeypatch.setattr(auth, "_signing_key", lambda _: KEY.public_key())


def test_on_a_laptop_the_header_says_who_you_are(client: TestClient) -> None:
    client.post("/api/captures", files=AUDIO, headers={"X-Owner-Id": "mira"})
    assert len(client.get("/api/captures", headers={"X-Owner-Id": "mira"}).json()) == 1
    assert client.get("/api/captures").json() == []


@pytest.mark.usefixtures("signed_in")
def test_a_valid_token_is_its_owner(client: TestClient) -> None:
    assert client.post("/api/captures", files=AUDIO, headers=bearer(token())).status_code == 201
    assert len(client.get("/api/captures", headers=bearer(token())).json()) == 1
    theirs = token(sub="jacob-uid")
    assert client.get("/api/captures", headers=bearer(theirs)).json() == []


@pytest.mark.usefixtures("signed_in")
def test_deployed_the_header_is_not_enough(client: TestClient) -> None:
    response = client.get("/api/captures", headers={"X-Owner-Id": "mira"})
    assert response.status_code == 401
    assert response.headers["WWW-Authenticate"] == "Bearer"


@pytest.mark.usefixtures("signed_in")
@pytest.mark.parametrize(
    "bad",
    [
        token(aud="someone-elses-project"),
        token(iss="https://securetoken.google.com/someone-elses-project"),
        token(exp=datetime.now(UTC) - timedelta(minutes=1)),
        token(key=OTHER_KEY),
        token(sub=None),
        token(sub=""),
        jwt.encode(
            {"sub": "mira-uid"}, "a-shared-secret-at-least-32-bytes-long", algorithm="HS256"
        ),
        "not a token",
    ],
)
def test_a_bad_token_is_refused(client: TestClient, bad: str) -> None:
    assert client.get("/api/captures", headers=bearer(bad)).status_code == 401


@pytest.mark.usefixtures("signed_in")
def test_it_must_be_a_bearer_token(client: TestClient) -> None:
    headers = {"Authorization": f"Basic {token()}"}
    assert client.get("/api/captures", headers=headers).status_code == 401


def test_events_need_a_login_too(client: TestClient, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr(settings, "firebase_project_id", PROJECT)
    assert client.post("/api/events", json={"name": "app_opened"}).status_code == 401
