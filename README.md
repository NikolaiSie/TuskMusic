# Tusk

*Hum it before you lose it.*

You snap the beat and hum the line. The app follows your beat, puts the notes on a staff, and shades each note by how sure it is of the pitch and the timing. Tap a faint note to see what else it might have been. Every capture lands in an inbox, and you can export it as a MIDI file. A circle of fifths shows what key the melody is in.

Tusk started as Team Elephant's project for ENGI E4502 at Columbia (Aidan Scamby, Jacob Lundqist, Mira Hout, Nikolai Sie and Shivi Tiwari), which is why the code still says `Elephant`.

## How it fits together

```
 iOS app (SwiftUI)  ──HTTPS/JSON──▶  Server (FastAPI, Python)  ──SQLAlchemy──▶  Database
   ios/                                server/app/                              SQLite (laptop, CI)
   record, staff, files, key map         API, transcriber, analytics page         Postgres (deployed, CI)
   Firebase Auth for sign-in             Cloud Run (deployed)                     Neon (deployed)
```

- **`ios/`**: the SwiftUI app. One tab each for Capture, Files and Key. Sign-in is Firebase Auth. It works offline: it turns each take into notes on the phone (`ios/Elephant/Transcribe/`) and keeps captures there, backing them up to the server when it can.
- **`server/`**: the FastAPI service. It backs up captures, turns each recording into notes and a key with the Python transcriber the phone's is ported from, and serves an analytics page at `/analytics`. Tables are in `server/app/models.py`, with Alembic migrations in `server/migrations/`.
- **`docs/openapi.json`**: the API the app is built against. A test fails if the server drifts from it; `make openapi` regenerates it after a deliberate change.
- **`eval/`**: thirty hummed fragments with known notes, and the scorer (`make eval` for the server's transcriber, `make ios-eval` for the phone's).
- **`docs/launch.md`**: what's left before the App Store. **`docs/decisions.md`**: why it's built this way.

## Run it

You need macOS with Xcode 16 or later, and [uv](https://docs.astral.sh/uv/) (`brew install uv`).

```sh
make setup      # install the server's dependencies, create the dev database
make server     # the API on http://localhost:8000; the analytics page at /analytics
```

Then open `ios/Elephant.xcodeproj`, pick your iPhone, and run. Login turns on only with a `GoogleService-Info.plist` in `ios/Elephant/` (gitignored); without one the app skips it and the server trusts the `X-Owner-Id` header. The simulator has no useful microphone, so test capture on a real phone.

To point a debug build at your laptop, write its address into a gitignored file and build again:

```sh
rm -f ios/Elephant/Services/LocalServer.plist && /usr/libexec/PlistBuddy \
  -c "Add :URL string http://$(ipconfig getifaddr en0):8000" ios/Elephant/Services/LocalServer.plist
```

Delete the file to go back to the deployed server. A release build always uses the deployed server. For one run from Xcode, `ELEPHANT_API_URL` under *Edit Scheme › Run › Environment Variables* does the same and wins over the file.

Before every push:

```sh
make check      # lint, types, tests, migrations
make ios-test   # the app's unit tests, if you touched ios/
```

`make help` lists everything else.

## Deploy it

Every push to `main` runs CI (`.github/workflows/ci.yml`). If the checks pass, it builds `server/Dockerfile`, pushes the image to Artifact Registry and deploys it to Cloud Run as `tusk-api`. Migrations run as each instance starts. There is no server to patch and no backup to run: Cloud Run scales to zero when nobody is using the app, and Neon keeps the database and its history.

| Piece | Service | What it costs at launch |
| --- | --- | --- |
| API and transcriber | Google Cloud Run, `us-east4`, 2 GiB, at most 3 instances | Inside the free tier at low traffic |
| Database (captures, recordings, events) | Neon Postgres, AWS `us-east-1` | Free tier: 0.5 GB, about 1,000 thirty-second recordings |
| Sign-in | Firebase Auth | Free |
| Images | Artifact Registry | A few cents a month |
| HTTPS | Cloud Run's `*.run.app` address | Free |

Check the current pricing pages before relying on these. When the database nears 0.5 GB, either move recordings to Cloud Storage (`captures.py` and the `audio` column) or move to Neon's paid plan. The first backup after the service has been idle waits for an instance to start and load librosa. Nobody waits on it, because the phone reads its own notes; if it ever matters, add `--min-instances 1` to the deploy step, at a few dollars a month.

### One-time setup

1. **Firebase.** Create a Firebase project; its Google Cloud project hosts everything else. Link a billing account, which moves it to the pay-as-you-go plan that Cloud Run needs. Under *Authentication*, turn on Email/Password and Google.
2. **The app's identity.** Choose a bundle ID you own, such as `com.yourname.tusk`, and put it in the Xcode project's `PRODUCT_BUNDLE_IDENTIFIER` (the app and the tests). Add an iOS app with that bundle ID in Firebase, download its `GoogleService-Info.plist` into `ios/Elephant/` (gitignored), and set the `GOOGLE_URL_SCHEME` build setting to the plist's `REVERSED_CLIENT_ID`.
3. **Neon.** Create a project at [neon.tech](https://neon.tech) on Postgres 18 in AWS `us-east-1`, the closest region to `us-east4`. Copy the direct connection string (not the pooled one).
4. **Google Cloud.** Run the setup script once, signed in to `gcloud` as the project's owner. It asks for the Neon string and an `/analytics` password, stores both in Secret Manager, and sets up keyless deploys from this repo's `main`:
   ```sh
   PROJECT=<firebase-project-id> sh scripts/setup-gcp.sh
   ```
5. **GitHub.** Run the three `gh variable set` commands the script prints, then push to `main`. The `deploy` job is skipped until those variables exist. Also set `CONTACT_EMAIL`, the address the public `/privacy` and `/support` pages give: `gh variable set CONTACT_EMAIL --body <address>`.
6. **The app's server address.** After the first deploy, put the service's URL (the script prints the command that finds it) in `ios/Elephant/Services/APIConfig.swift`. Until then the app points at a placeholder that never resolves.

Setting a budget alert on the billing account is also worthwhile.

### Running it

- Logs: `gcloud run services logs read tusk-api --region us-east4` (or Cloud Run in the console).
- Analytics: `<service URL>/analytics`, with the password from step 4 and any username.
- A transcriber score on that page: `ELEPHANT_DATABASE_URL=<the Neon URL, with postgresql+psycopg://> make eval`.
- A secret changes with `gcloud secrets versions add tusk-database-url --data-file=-`, then a redeploy.
