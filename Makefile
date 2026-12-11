# Run `make check` before every push: it is what CI runs on Linux.
# `make ios-test` runs the app's unit tests on the simulator.

SIM ?= iPhone 17
UV  := cd server && uv run

.PHONY: help setup server check lint types test migrations openapi eval ios-build ios-test ios-eval ios-lint

help:            ## List the targets
	@grep -E '^[a-z-]+:.*##' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  %-12s %s\n", $$1, $$2}'

setup:           ## Install the server's dependencies, create the dev database
	cd server && uv sync && uv run alembic upgrade head

server:          ## Run the API on http://localhost:8000 (0.0.0.0 so a phone on the same Wi-Fi reaches it)
	$(UV) uvicorn app.main:app --reload --host 0.0.0.0 --port 8000

check: lint types test migrations  ## Everything CI runs on Linux
	@echo "\n  make check passed. Run make ios-test too if you touched ios/."

lint:            ## Ruff: lint and format
	$(UV) ruff check . ../eval
	$(UV) ruff format --check . ../eval

types:           ## mypy, strict
	$(UV) mypy

test:            ## The server suite, with the coverage gate
	$(UV) pytest --cov

migrations:      ## Migrations apply from zero and match the models
	cd server && ELEPHANT_DATABASE_URL=sqlite:////tmp/elephant-migrations.db uv run sh -c 'rm -f /tmp/elephant-migrations.db && alembic upgrade head && alembic check && alembic downgrade base'

openapi:         ## Regenerate docs/openapi.json after a deliberate API change
	$(UV) python -c "import json; from app.main import app; print(json.dumps(app.openapi(), indent=2, sort_keys=True))" > ../docs/openapi.json

eval:            ## Score the transcriber against eval/fragments and record it for /analytics
	uv run --project server python eval/score.py --record

ios-build:       ## Build the app for the simulator
	cd ios && xcodebuild -project Elephant.xcodeproj -scheme Elephant -destination 'platform=iOS Simulator,name=$(SIM)' -derivedDataPath build -quiet build

ios-test:        ## Build and run the app's unit tests on the simulator
	cd ios && rm -rf build/TestResults.xcresult && xcodebuild -project Elephant.xcodeproj -scheme Elephant -destination 'platform=iOS Simulator,name=$(SIM)' -derivedDataPath build -resultBundlePath build/TestResults.xcresult -quiet test

ios-eval:        ## Score the phone's transcriber on eval/fragments, as `make eval` scores the server's
	cd ios && TEST_RUNNER_TUSK_EVAL=1 xcodebuild -project Elephant.xcodeproj -scheme Elephant -destination 'platform=iOS Simulator,name=$(SIM)' -derivedDataPath build -quiet test -only-testing:ElephantTests/TranscriberEvalTests
	uv run --project server python eval/score.py --predictions eval/swift-out
	uv run --project server python eval/score_key.py --predictions eval/swift-out

ios-lint:        ## SwiftLint (brew install swiftlint)
	cd ios && swiftlint lint --strict
