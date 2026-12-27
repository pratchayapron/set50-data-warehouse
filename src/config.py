"""Settings for the whole project, read once from the .env file."""
import os
from pathlib import Path

from dotenv import load_dotenv

PROJECT_DIR = Path(__file__).resolve().parent.parent
load_dotenv(PROJECT_DIR / ".env")

SEED_DIR = PROJECT_DIR / "data" / "seed"
RAW_PRICES_DIR = PROJECT_DIR / "data" / "raw" / "prices"
RAW_BOT_DIR = PROJECT_DIR / "data" / "raw" / "bot"
SQL_DIR = PROJECT_DIR / "sql"
LOG_DIR = PROJECT_DIR / "logs"

DB_HOST = os.getenv("DB_HOST", "localhost")
DB_PORT = int(os.getenv("DB_PORT", "5432"))
DB_NAME = os.getenv("DB_NAME", "set50_dw")
DB_USER = os.getenv("DB_USER", "postgres")
DB_PASSWORD = os.getenv("DB_PASSWORD", "")

BOT_API_TOKEN = os.getenv("BOT_API_TOKEN", "").strip()
START_DATE = os.getenv("START_DATE", "2021-01-01")

# When loading new data, also re-load this many days before the last date we
# already have, in case the source corrected recent values.
LOOKBACK_DAYS = 5

for folder in (RAW_PRICES_DIR, RAW_BOT_DIR, LOG_DIR):
    folder.mkdir(parents=True, exist_ok=True)
