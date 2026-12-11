from fastapi.testclient import TestClient


def test_health_reaches_the_database(client: TestClient) -> None:
    assert client.get("/health").json() == {"status": "ok"}


def test_a_fresh_clone_gets_its_database_folder(tmp_path) -> None:  # type: ignore[no-untyped-def]
    from app.db import make_engine

    engine = make_engine(f"sqlite:///{tmp_path / 'var' / 'x.db'}")
    engine.connect().close()
    engine.dispose()
    assert (tmp_path / "var" / "x.db").exists()
