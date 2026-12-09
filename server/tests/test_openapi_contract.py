"""The API the app is built against is docs/openapi.json. Changing it is a decision.

If this fails, the API changed. If you meant it: run `make openapi`, commit the
new file, and update the app's models (ios/Elephant/Models/) to match.
"""

import json
from pathlib import Path

from app.main import app

SNAPSHOT = Path(__file__).resolve().parents[2] / "docs" / "openapi.json"


def test_the_api_matches_the_committed_contract() -> None:
    assert json.loads(SNAPSHOT.read_text()) == app.openapi()
