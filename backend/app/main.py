from fastapi import FastAPI, Request

from .config import get_settings
from .routers import auth, calendar, customers, jobs, services, sync

API_VERSION = "1.1.0"

OPENAPI_TAGS = [
    {"name": "auth", "description": "Register a business, sign in (throttled on failures) and read the signed-in user."},
    {"name": "customers", "description": "Tenant-scoped customer records, paginated and searchable."},
    {"name": "services", "description": "What the business offers, with duration and price."},
    {"name": "jobs", "description": "Bookings, overlap checks and the job status state machine."},
    {"name": "calendar", "description": "Conflicts, agenda in the business time zone and free slots."},
    {"name": "sync", "description": "Offline sync: idempotent batched push, seq-cursor change feed, conflict log."},
    {"name": "meta", "description": "Health check for containers and load balancers."},
]

# Paths that serve the interactive docs pages, which load Swagger UI / ReDoc assets.
DOCS_PATHS = ("/docs", "/redoc", "/openapi.json")

# OWASP API8 (security misconfiguration): a JSON API needs no framing, sniffing,
# referrers or caching of authenticated responses.
SECURITY_HEADERS = {
    "X-Content-Type-Options": "nosniff",
    "X-Frame-Options": "DENY",
    "Referrer-Policy": "no-referrer",
    "Cross-Origin-Resource-Policy": "same-origin",
    "Cache-Control": "no-store",
}
API_CSP = "default-src 'none'; frame-ancestors 'none'"

_settings = get_settings()

app = FastAPI(
    title="FieldBook API",
    version=API_VERSION,
    description="Backend for FieldBook Mobile: appointments and field-service jobs, built for offline-first sync.",
    openapi_tags=OPENAPI_TAGS,
    license_info={"name": "MIT", "url": "https://github.com/mr-mohamad-mr/fieldbook-mobile/blob/main/LICENSE"},
    docs_url="/docs" if _settings.docs_enabled else None,
    redoc_url="/redoc" if _settings.docs_enabled else None,
    openapi_url="/openapi.json" if _settings.docs_enabled else None,
    max_body_size=_settings.max_body_bytes,
)


@app.middleware("http")
async def security_headers(request: Request, call_next):
    response = await call_next(request)
    for name, value in SECURITY_HEADERS.items():
        response.headers.setdefault(name, value)
    if not request.url.path.startswith(DOCS_PATHS):
        response.headers.setdefault("Content-Security-Policy", API_CSP)
    return response


app.include_router(auth.router)
app.include_router(customers.router)
app.include_router(services.router)
app.include_router(jobs.router)
app.include_router(calendar.router)
app.include_router(sync.router)


@app.get("/health", tags=["meta"])
def health() -> dict[str, str]:
    return {"status": "ok"}
