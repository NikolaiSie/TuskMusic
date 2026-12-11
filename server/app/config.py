"""Settings, read from the environment (or server/.env) so no secret lives in the repo."""

from pathlib import Path

from pydantic_settings import BaseSettings, SettingsConfigDict

SERVER_DIR = Path(__file__).resolve().parent.parent


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=SERVER_DIR / ".env", env_prefix="ELEPHANT_")

    # SQLite on a laptop and in most of CI; Postgres when deployed, and in one CI job.
    database_url: str = f"sqlite:///{SERVER_DIR / 'var' / 'elephant.db'}"
    # The largest recording the API accepts. A hummed idea is seconds, not minutes.
    max_upload_bytes: int = 10 * 1024 * 1024
    # Set this when deployed: the server then requires a Firebase ID token from this project.
    # Unset on a laptop, it trusts the X-Owner-Id header instead.
    firebase_project_id: str | None = None
    # The password for /analytics and its JSON. Required once deployed (with a Firebase project
    # set, the page refuses everyone without one); unset on a laptop, the page is open.
    analytics_password: str | None = None
    # The address the privacy policy and support pages give for questions and requests. Set when
    # deployed, from the CONTACT_EMAIL repository variable (.github/workflows/ci.yml); App
    # Review expects one. Unset, the pages say there is none yet.
    contact_email: str | None = None
    # The eval fragments, listed on /analytics. The deployed image has none, so there the list
    # is empty; run `make eval` against the deployed database to record a score.
    eval_dir: Path = SERVER_DIR.parent / "eval"


settings = Settings()
