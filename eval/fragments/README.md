# The thirty fragments

The ground truth every build is scored against (`make eval`). Each fragment is two files with the same name:

| File | What it is |
| --- | --- |
| `NNN-short-name.m4a` | A hummed line, 3–15 seconds, snaps first, recorded on a phone |
| `NNN-short-name.json` | The notes that were actually sung, checked by ear |

```json
{ "sungBy": "aidan", "checkedBy": "mira", "notes": [ { "midi": 64, "onsetBeat": 4 }, { "midi": 64, "onsetBeat": 5 } ] }
```

A fragment may also carry `"key": "D minor"`, the key it was sung in, spelled as on the Key tab's circle of fifths (`F♯ minor`, `B♭ major`). [`score_key.py`](../score_key.py) scores the key detector against those.

The notes are the tune as written, in the key it was sung in: where the singer was late or hit a different note, the truth keeps the tune's beat and the tune's note. A note repeated without a break is still two notes.

`onsetBeat` counts from the first snap, as on the wire: four snaps of count-in and the first note on the next beat is beat 4.

Rules:

- How to record one: open the app, snap four times at the tempo you'll hum, then hum. Keep it to one phrase.
- Never tune the transcriber on a fragment and then report its score on the same fragment as progress. Tune on the odd-numbered fragments (`eval/score.py --split tune`) and report progress on the even-numbered ones (`--split held`). If the set gets too familiar, record ten new ones.
- Mix singers, keys and tempos. Thirty fragments from one voice measure one voice.
- Recordings of copyrighted songs stay short (a phrase, not a chorus) and never leave this repo.
