import pytest
from fastapi.testclient import TestClient


def test_an_event_is_recorded(client: TestClient) -> None:
    response = client.post(
        "/api/events", json={"name": "capture_started", "properties": {"bpm": 92}}
    )
    assert response.status_code == 204


@pytest.mark.parametrize("name", ["", "Capture Started", "1st", "x" * 65])
def test_event_names_are_snake_case(client: TestClient, name: str) -> None:
    assert client.post("/api/events", json={"name": name}).status_code == 422
