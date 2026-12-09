"""Score the transcriber against the hummed fragments whose true notes are written down.

Each fragment is a recording plus a .json of the notes Mira (or whoever checked it
by ear) says were sung:

    eval/fragments/014-ode-to-joy.m4a
    eval/fragments/014-ode-to-joy.json   {"notes": [{"midi": 64, "onsetBeat": 0}, ...]}

Note accuracy is the share of true notes the transcriber found at the right pitch
within a quarter beat of the right place. It is printed, written to eval/metrics.txt,
and (with --record) stored for the analytics page.

Run it with `make eval`. To record a score on the deployed server's page, point it at that
database: `ELEPHANT_DATABASE_URL=<the Neon URL> make eval`.
"""

import argparse
import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT.parent / "server"))

from app.transcribe import transcribe  # noqa: E402

TOLERANCE_BEATS = 0.25


def current_commit() -> str:
    """The commit being scored, or "local" outside a git checkout."""
    try:
        out = subprocess.run(
            ["git", "rev-parse", "HEAD"],  # noqa: S607 (whichever git is on PATH)
            cwd=ROOT,
            capture_output=True,
            text=True,
            check=True,
        )
    except (OSError, subprocess.CalledProcessError):
        return "local"
    return out.stdout.strip()


def score_one(audio: Path, truth: list[dict[str, float]]) -> tuple[int, int]:
    found = transcribe(audio).notes
    hits = 0
    unused = list(found)
    for note in truth:
        match = next(
            (
                f
                for f in unused
                if f.midi == note["midi"]
                and abs(f.onset_beat - note["onsetBeat"]) <= TOLERANCE_BEATS
            ),
            None,
        )
        if match is not None:
            hits += 1
            unused.remove(match)
    return hits, len(truth)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--record", action="store_true", help="store the run for /analytics")
    args = parser.parse_args()

    pairs = sorted((p.with_suffix(".m4a"), p) for p in (ROOT / "fragments").glob("*.json"))
    hits = total = 0
    for audio, truth_file in pairs:
        h, t = score_one(audio, json.loads(truth_file.read_text())["notes"])
        print(f"{audio.stem:40} {h:3}/{t:<3}")
        hits, total = hits + h, total + t
    accuracy = hits / total if total else 0.0
    print(f"\n{len(pairs)} fragments, note accuracy {accuracy:.1%}")
    (ROOT / "metrics.txt").write_text(f"note_accuracy {accuracy:.4f}\nfragments {len(pairs)}\n")

    if args.record:
        from app.db import SessionLocal
        from app.models import EvalRun

        run = EvalRun(commit=current_commit(), fragments=len(pairs), note_accuracy=accuracy)
        with SessionLocal() as session:
            session.add(run)
            session.commit()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
