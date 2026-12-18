from functools import lru_cache

from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_prefix="FIELDBOOK_", env_file=".env", extra="ignore")

    database_url: str = "sqlite:///./fieldbook.db"
    # Development default only. Always override FIELDBOOK_SECRET_KEY in production.
    secret_key: str = "dev-only-change-me-dev-only-change-me"
    jwt_algorithm: str = "HS256"
    access_token_minutes: int = 60
    default_page_size: int = 20
    max_page_size: int = 100
    # Failed-login throttling (see app/ratelimit.py). Failures inside the window
    # beyond the limit get 429 with Retry-After until the oldest one expires.
    login_throttle_enabled: bool = True
    login_max_failures_per_account: int = 5
    login_max_failures_per_ip: int = 20
    login_window_seconds: int = 900


@lru_cache
def get_settings() -> Settings:
    return Settings()
