# CLAUDE.md

Tusk: a SwiftUI app (`ios/`) and a FastAPI server (`server/`). The README explains how they fit together and how to deploy.

- **`docs/launch.md`** is the plan for getting to the App Store: where things stand, and a checklist of what's left. Start there. Keep it current: tick items off, and update "Where things stand" when something lands.
- **`docs/decisions.md`** says why the code is built the way it is. Don't reverse one of those decisions without the person agreeing, and record the change there when they do.

The project began as a Columbia course project, Team Elephant. That's why the code says `Elephant`. Leave those names alone (`docs/launch.md` explains why).

## Rules

- **Tests come with the code.** New server behavior gets a pytest test; new Swift logic that isn't a view gets a Swift Testing test.
- **Every model change gets a migration** (`cd server && uv run alembic revision --autogenerate -m "..."`). Read the generated file before committing it.
- **Every API change regenerates the contract** (`make openapi`), and the app's models in `ios/Elephant/Models/` are updated to match.
- **Match the code around you.** Python is type-hinted (mypy strict), ruff-formatted, 100 columns. Swift is SwiftLint clean.
- **No secrets in any file.** Local config goes in `server/.env` (gitignored).
- **Before calling work done,** run `make check`, plus `make ios-test` if `ios/` changed, and report failures with their output.
- **Work on `dev`.** Commit to `dev` and push straight to `origin dev`; CI checks every push there. Pull requests are mainly for merging `dev` into `main`.
- **A push to `main` deploys** the server to Cloud Run once CI passes (README, "Deploy it"), so `main` changes only by merging a pull request from `dev`.

## Commands

```sh
make help        # everything, listed
make setup       # once: dependencies, dev database
make server      # run the API on :8000
make check       # what CI runs on Linux
make ios-test    # the app's unit tests
make openapi     # after a deliberate API change
make eval        # score the transcriber (server)
make ios-eval    # score the phone's copy of it; the two must agree
```
