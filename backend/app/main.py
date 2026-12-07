from fastapi import FastAPI

from .routers import auth, customers, jobs, services

app = FastAPI(
    title="FieldBook API",
    version="0.1.0",
    description="Backend for FieldBook Mobile: appointments and field-service jobs.",
)

app.include_router(auth.router)
app.include_router(customers.router)
app.include_router(services.router)
app.include_router(jobs.router)


@app.get("/health", tags=["meta"])
def health():
    return {"status": "ok"}
