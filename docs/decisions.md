# Decisions

The choices the code is built on, and why. The course repo (GitLab, `mobileappdevelopmentios/ENG4502/elephant`, branch `dev`) has the full decision records and their history. Change one of these on purpose, not by drift.

## An app, a Python server, a SQL database

The SwiftUI app talks JSON over HTTPS to a FastAPI server, which keeps everything in a SQL database through SQLAlchemy.

- **Why a server:** the transcriber needs Python's audio tools (librosa's pYIN, onset detection). On a server it can be scored against `eval/` on every change. The analytics page is the server's own, not a vendor console.
- **Rejected:** app + Firebase only (nowhere to run Python, and the transcriber couldn't be scored in CI); a Node server (weaker audio libraries).

## Transcribe on the server

`transcribe(audio) -> Transcription` in `server/app/transcribe/` turns a recording into a tempo, beat onsets, notes with pitch and timing confidence, and a key. The interface is fixed; the body can change freely, and `make eval` says whether a change helped.

- **Rejected for now:** on the phone. It would work offline and cost nothing to run, but pitch tracking would have to be written by hand, and it could only be scored on a Mac.
- **Cost:** each capture needs the network and waits a few seconds for the upload and transcription.

## Sign-in with Firebase Auth; the server checks the token itself

The app signs in with Firebase (Google, or email and password) and sends the ID token as `Authorization: Bearer`. `server/app/auth.py` checks its signature against Google's public keys, its audience and issuer (the Firebase project), and its expiry, then uses the Firebase user ID as the owner of everything that person makes. The server stores no passwords and doesn't use the Firebase Admin SDK.

- **On a laptop** (`ELEPHANT_FIREBASE_PROJECT_ID` unset) the server trusts an `X-Owner-Id` header instead, so the repo runs with no Firebase setup. Deployed, the variable is always set.
- **Someone else's capture is a 404, not a 403:** the server doesn't confirm that it exists.
- **Sign in with Apple** was left out only because the course team had free Apple accounts. The App Store needs it now (`docs/launch.md`).
- **Known gap:** a disabled user's token keeps working until it expires (up to an hour), because revocation isn't checked.

## Recordings live in the database

Each recording is kept in `captures.audio` (Postgres `bytea`), deferred so listing captures doesn't load them. They are kept so old captures can be re-run through a better transcriber and bad results debugged. Nothing serves them back yet; a route that does needs the same owner check as the other capture routes.

- **Size:** about 16 KB per second, so a 30-second take is about 480 KB. The API refuses uploads over 10 MB.
- **Why not object storage:** one fewer service and credential, and one backup covers everything. When the database gets big, moving `audio` to Cloud Storage touches `routes/captures.py` and that one column.

## SQLite on a laptop, Postgres deployed

The code uses only portable SQLAlchemy types, so the same code runs on both. CI runs the test suite on both, because they differ: SQLite drops time zones (handled in `schemas.py`) and doesn't enforce foreign keys unless asked. Every model change gets an Alembic migration, and `make check` applies all of them from scratch and confirms that the models match them.

## The API is a contract

`docs/openapi.json` is the API the app is built against. `tests/test_openapi_contract.py` fails if the server's schema drifts from it. A deliberate change means running `make openapi` and updating `ios/Elephant/Models/` to match. JSON keys are camelCase (`schemas.py`), so Swift decodes them as they are.

## Hosting: Cloud Run and Neon (2026-12-08)

The server runs on Cloud Run (`us-east4`), with Postgres on Neon (AWS `us-east-1`) and sign-in on Firebase. GitHub Actions deploys `main` once CI passes, signing in without a stored key. Secrets live in Secret Manager. The README's "Deploy it" section has the setup.

- **Replaced:** the course's Compute Engine VM, Docker Compose and Caddy, at about $47 a month. Most of that was the load balancer and NAT that Columbia's no-public-IP rule forced.
- **Why:** near zero cost at launch traffic, no server to patch, and Neon handles backups. The Dockerfile needed almost no change.
- **Runner-up:** a $5 VPS running the old Compose file. Even less change, but you patch it and back it up yourself.
- **Costs of the choice:** after the app has been idle, the first upload waits for an instance to start and load librosa (add `--min-instances 1` if that hurts). Neon's free tier holds 0.5 GB, about 1,000 thirty-second recordings.
- **Limits that cap the bill:** 2 GiB, 1 CPU, 4 requests at a time per instance, at most 3 instances (`.github/workflows/ci.yml`).
