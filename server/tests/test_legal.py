import pytest
from fastapi.testclient import TestClient

from app.config import settings


@pytest.mark.parametrize("path", ["/privacy", "/support"])
def test_the_pages_are_public(
    client: TestClient, monkeypatch: pytest.MonkeyPatch, path: str
) -> None:
    # App Store Connect and App Review open these with no account.
    monkeypatch.setattr(settings, "firebase_project_id", "tusk-music")
    response = client.get(path)
    assert response.status_code == 200
    assert response.headers["content-type"].startswith("text/html")


@pytest.mark.parametrize("path", ["/privacy", "/support"])
def test_the_pages_give_the_contact_address(
    client: TestClient, monkeypatch: pytest.MonkeyPatch, path: str
) -> None:
    monkeypatch.setattr(settings, "contact_email", "help@example.com")
    assert 'href="mailto:help@example.com"' in client.get(path).text


def test_with_no_address_set_the_pages_say_where_to_look(
    client: TestClient, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr(settings, "contact_email", "")
    page = client.get("/privacy").text
    assert "mailto:" not in page
    assert "App Store listing" in page


def test_the_policy_covers_what_app_review_asks(client: TestClient) -> None:
    page = client.get("/privacy").text
    for promise in [
        "email address",
        "recording",
        "Google Cloud",
        "Neon",
        "Firebase",
        "no ads",
        "does not sell",
        "Delete Account",
    ]:
        assert promise in page


def test_the_pages_are_not_part_of_the_api(client: TestClient) -> None:
    paths = client.get("/openapi.json").json()["paths"]
    assert "/privacy" not in paths
    assert "/support" not in paths


def test_the_policy_says_an_account_is_optional(client: TestClient) -> None:
    # Without an account nothing leaves the phone, and the App Privacy answers depend on that.
    page = client.get("/privacy").text
    assert "An account is optional" in page
    assert "sends nothing to us" in page
