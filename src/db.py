"""Database helpers: one place that knows how to connect to PostgreSQL."""
from datetime import date
from pathlib import Path

import psycopg
from sqlalchemy import create_engine
from sqlalchemy.engine import URL

from src import config


def get_engine():
    """SQLAlchemy engine, used by pandas to write DataFrames into tables."""
    url = URL.create(
        "postgresql+psycopg",
        username=config.DB_USER,
        password=config.DB_PASSWORD,
        host=config.DB_HOST,
        port=config.DB_PORT,
        database=config.DB_NAME,
    )
    return create_engine(url)


def connect():
    """Plain psycopg connection, used to run SQL files."""
    return psycopg.connect(
        host=config.DB_HOST,
        port=config.DB_PORT,
        dbname=config.DB_NAME,
        user=config.DB_USER,
        password=config.DB_PASSWORD,
    )


def run_sql_file(path: Path) -> None:
    """Run every statement in one .sql file inside a single transaction."""
    sql_text = path.read_text(encoding="utf-8")
    with connect() as conn:
        conn.execute(sql_text)


def fetch_one(query: str):
    """Return the first column of the first row, or None."""
    with connect() as conn:
        row = conn.execute(query).fetchone()
    return row[0] if row else None


def last_loaded_date(table: str) -> date | None:
    """Watermark for incremental loads: the newest date already in a fact table.

    Returns None when the table does not exist yet or is empty (first run).
    """
    exists = fetch_one(f"SELECT to_regclass('{table}') IS NOT NULL")
    if not exists:
        return None
    return fetch_one(
        f"SELECT max(d.full_date) FROM {table} f JOIN dw.dim_date d USING (date_key)"
    )
