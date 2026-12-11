# Decisions

The choices the code is built on, and why. The course repo (GitLab, `mobileappdevelopmentios/ENG4502/elephant`, branch `dev`) has the full decision records and their history. Change one of these on purpose, not by drift.

## An app, a Python server, a SQL database

The SwiftUI app talks JSON over HTTPS to a FastAPI server, which keeps everything in a SQL database through SQLAlchemy.

- **Why a server:** accounts and a backup of every capture, the Python transcriber scored against `eval/` on every change, and an analytics page of our own rather than a vendor console. Since 2026-12-10 the app no longer needs it to work (below).
- **Rejected:** app + Firebase only (nowhere to run Python, and the transcriber couldn't be scored in CI); a Node server (weaker audio libraries).

## Transcribe on the phone, and on the server (2026-12-10)

The app works with no network. `transcribe(audio) -> Transcription` exists twice: in Python in `server/app/transcribe/`, and ported step for step to Swift in `ios/Elephant/Transcribe/` (librosa's pYIN included). The phone reads every take itself, so notes appear at once, online or not. The server still transcribes every recording it is sent, so old captures can be re-run and the eval keeps scoring in CI.

- **The two must agree.** `make eval` scores the Python and `make ios-eval` scores the Swift, with the same scripts and fragments. On the day of the port they matched on every fragment (46.2% of notes, 18 of 29 keys). A change to the transcriber is made in both, and is not done until both scores move together.
- **Why the change:** people capture ideas where there is no signal, and the course version could do nothing offline. The person asked for it on 2026-12-10, knowing it reverses the decision below.
- **Replaced:** transcribing only on the server. It kept one transcriber, scored in CI on Linux, at the cost of needing the network for every capture.
- **Cost:** two transcribers to keep in step, and the Swift one is scored only on a Mac (it runs in the simulator).

## Captures live on the phone; the server is a backup (2026-12-10)

`CaptureStore` keeps every capture and its recording on the phone, in a folder per account. Changes are saved there first. `Backup` uploads new captures, sends changes, and brings back captures the phone doesn't have (from another phone or a reinstall) whenever the app is open and online. With no network it waits.

- **One id everywhere.** The phone makes the capture's UUID and sends it with the upload (`POST /api/captures` takes `id` and `createdAt`), so a retried upload is not a second capture.
- **Conflicts:** a change made on this phone and not yet sent wins. Otherwise the server's status, name and key win, so a change made on another phone arrives.
- **A capture brought back from the server** has its notes but not its recording on the new phone. Nothing in the app needs the recording.

## No account needed; signing in adds the backup (2026-12-11)

The app opens straight to its tabs and works fully without an account: transcribing, storing, playback and export all happen on the phone. Signing in (Files → Account) turns on the backup to the server. Before this the sign-in screen came first, which App Review rejects for an app whose features don't need an account (Guideline 5.1.1), and which made the first launch need a network.

- **Captures made without an account move into the first account that signs in on the phone** (`CaptureStore.adopt`), and are backed up from there. Signing out shows the account-less captures again (none, after that move); the account's own stay on the phone in their folder until someone signs back in.
- **Nothing is sent for someone not signed in**, analytics included (`Login.mayUseServer`). So the App Privacy answers and the privacy policy say data is collected only once you sign in.
- **With no `GoogleService-Info.plist`** (a clone running against a laptop server) there is no login at all, and everything is backed up with no account, as before.

## Sign-in with Firebase Auth; the server checks the token itself

The app signs in with Firebase (Google, or email and password) and sends the ID token as `Authorization: Bearer`. `server/app/auth.py` checks its signature against Google's public keys, its audience and issuer (the Firebase project), and its expiry, then uses the Firebase user ID as the owner of everything that person makes. The server stores no passwords and doesn't use the Firebase Admin SDK.

- **On a laptop** (`ELEPHANT_FIREBASE_PROJECT_ID` unset) the server trusts an `X-Owner-Id` header instead, so the repo runs with no Firebase setup. Deployed, the variable is always set.
- **Someone else's capture is a 404, not a 403:** the server doesn't confirm that it exists.
- **Sign in with Apple** was left out only because the course team had free Apple accounts. The App Store needs it now (`docs/launch.md`).
- **Known gap:** a disabled user's token keeps working until it expires (up to an hour), because revocation isn't checked.

## Recordings live in the database

On the server, each recording is kept in `captures.audio` (Postgres `bytea`), deferred so listing captures doesn't load them. They are kept so old captures can be re-run through a better transcriber and bad results debugged. Nothing serves them back yet; a route that does needs the same owner check as the other capture routes.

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
