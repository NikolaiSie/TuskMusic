# The server as deployed on Cloud Run. Same base image as CI, so what passes `make check` is
# what runs. .github/workflows/ci.yml builds it and deploys it from main.
FROM ghcr.io/astral-sh/uv:python3.13-bookworm-slim

ENV UV_COMPILE_BYTECODE=1 \
    UV_LINK_MODE=copy \
    PYTHONUNBUFFERED=1 \
    PATH="/app/.venv/bin:$PATH" \
    # librosa compiles parts of itself with numba and caches the result; the app user can
    # write here and nowhere else.
    NUMBA_CACHE_DIR=/tmp/numba

WORKDIR /app

# Dependencies first, so a code-only change reuses this layer and rebuilds in seconds.
COPY pyproject.toml uv.lock ./
RUN uv sync --frozen --no-dev

COPY alembic.ini ./
COPY migrations ./migrations
COPY app ./app

RUN useradd --system --no-create-home elephant
USER elephant

EXPOSE 8000

# Migrate, then serve on the port Cloud Run names in $PORT (8000 anywhere else). Google's front
# end terminates HTTPS, so trust its X-Forwarded-* headers.
CMD ["sh", "-c", "alembic upgrade head && exec uvicorn app.main:app --host 0.0.0.0 --port ${PORT:-8000} --proxy-headers --forwarded-allow-ips='*'"]
