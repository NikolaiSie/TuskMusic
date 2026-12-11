"""Score the key detector against the fragments whose true key is written down.

A fragment's .json may carry the key it was sung in, checked by ear:

    eval/fragments/014-ode-to-joy.json   {"key": "D major", "notes": [...]}

Fragments without a "key" are skipped. A detected key counts only if it names the
same key, spelled as on the circle of fifths ("F♯ minor", "B♭ major"); no key is a
miss. The bar is 25 of 30.

Run it with `uv run --project server python eval/score_key.py`. With `--predictions DIR`
it scores the keys written in DIR/<fragment>.json instead (`make ios-eval`, for the phone).
"""

import argparse
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT.parent / "server"))

from app.transcribe import transcribe  # noqa: E402

BAR = 25 / 30


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--predictions", type=Path, help="score the keys in DIR/<fragment>.json")
    args = parser.parse_args()
    hits = total = 0
    for truth_file in sorted((ROOT / "fragments").glob("*.json")):
        truth = json.loads(truth_file.read_text()).get("key")
        if truth is None:
            continue
        if args.predictions is None:
            found = transcribe(truth_file.with_suffix(".m4a")).key
        else:
            found = json.loads((args.predictions / truth_file.name).read_text()).get("key")
        mark = "ok" if found == truth else "--"
        print(f"{truth_file.stem:40} {mark}  {truth:10} heard {found or 'no key'}")
        hits, total = hits + (found == truth), total + 1
    if total == 0:
        print("No fragment has a key written down yet.")
        return 0
    verdict = "meets" if hits / total >= BAR else "is under"
    print(
        f"\n{hits} of {total} keys right ({hits / total:.0%}), which {verdict} the bar of 25 of 30"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
