# syntax=docker/dockerfile:1

# ---- build: dependencies in a virtual environment, cached apart from the source
FROM python:3.12-slim-bookworm AS build
ENV PIP_DISABLE_PIP_VERSION_CHECK=1
RUN python -m venv /opt/venv
ENV PATH="/opt/venv/bin:$PATH"
RUN --mount=type=bind,source=requirements.txt,target=/tmp/requirements.txt \
    --mount=type=cache,target=/root/.cache/pip \
    pip install --no-compile -r /tmp/requirements.txt

# ---- runtime: the venv plus the app, no build cache, non-root
FROM python:3.12-slim-bookworm AS runtime

LABEL org.opencontainers.image.title="FieldBook API" \
      org.opencontainers.image.description="FastAPI backend for FieldBook Mobile: offline-first bookings and field-service jobs" \
      org.opencontainers.image.source="https://github.com/mr-mohamad-mr/fieldbook-mobile" \
      org.opencontainers.image.licenses="MIT" \
      org.opencontainers.image.version="1.1.0"

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PATH="/opt/venv/bin:$PATH" \
    FIELDBOOK_DATABASE_URL=sqlite:////data/fieldbook.db

RUN groupadd --system --gid 10001 fieldbook \
    && useradd --system --uid 10001 --gid fieldbook --no-create-home --shell /usr/sbin/nologin fieldbook \
    && mkdir -p /data && chown 10001:10001 /data

WORKDIR /app
COPY --link --from=build /opt/venv /opt/venv
# Application files stay root-owned and read-only to the service user; only /data is writable.
COPY --link alembic.ini ./
COPY --link alembic ./alembic
COPY --link app ./app
COPY --link --chmod=755 docker-entrypoint.sh ./

USER 10001:10001
VOLUME ["/data"]
EXPOSE 8000

HEALTHCHECK --interval=15s --timeout=3s --start-period=10s --retries=5 \
    CMD ["python", "-c", "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/health', timeout=2)"]

ENTRYPOINT ["./docker-entrypoint.sh"]
CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000", "--no-server-header"]
