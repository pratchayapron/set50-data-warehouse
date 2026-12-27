"""Extract: exchange rates and interbank interest rates from the Bank of Thailand API.

API facts (checked December 2026):
- Gateway: https://gateway.api.bot.or.th/ (the old apigw1.bot.or.th was retired)
- Header "Authorization: <token>" (the raw token, no "Bearer")
- One request may cover at most 31 days, so long ranges are split into chunks
- Quota is about 200 requests per hour; HTTP 429 means it is used up
"""
import json
import logging
import time
from datetime import date, datetime, timedelta
from pathlib import Path

import requests

from src import config, db

log = logging.getLogger(__name__)

GATEWAY = "https://gateway.api.bot.or.th"
ENDPOINTS = {
    # name: (path, extra query parameters)
    "fx": ("/Stat-ExchangeRate/v2/DAILY_AVG_EXG_RATE/", {}),
    "interbank": ("/Stat-InterbankTransactionRate/v2/INTRBNK_TXN_RATE/", {"term_type": "O/N"}),
}
WATERMARK_TABLE = {"fx": "dw.fact_fx_rate", "interbank": "dw.fact_interest_rate"}
MAX_DAYS_PER_REQUEST = 31
TIMEOUT_SECONDS = 30
MAX_ATTEMPTS = 3
PAUSE_SECONDS = 1


class BotApiError(Exception):
    pass


class QuotaExceeded(BotApiError):
    pass


def date_chunks(start: date, end: date, max_days: int = MAX_DAYS_PER_REQUEST):
    """Split [start, end] into back-to-back ranges of at most max_days days."""
    chunks = []
    while start <= end:
        chunk_end = min(start + timedelta(days=max_days - 1), end)
        chunks.append((start, chunk_end))
        start = chunk_end + timedelta(days=1)
    return chunks


def parse_rows(payload: dict) -> list[dict]:
    """Rows are in result.data.data_detail. A range with no business day
    returns one placeholder row whose values are all empty strings."""
    try:
        rows = payload["result"]["data"]["data_detail"]
    except (KeyError, TypeError) as e:
        raise BotApiError(f"Unexpected response shape: {e}") from e
    if isinstance(rows, dict):
        rows = [rows]
    return [r for r in rows if r.get("period")]


def get_chunk(session: requests.Session, path: str, params: dict) -> list[dict]:
    url = GATEWAY + path
    for attempt in range(1, MAX_ATTEMPTS + 1):
        try:
            resp = session.get(url, params=params, timeout=TIMEOUT_SECONDS)
        except requests.RequestException as e:
            problem = f"network error: {type(e).__name__}"
        else:
            if resp.status_code == 200:
                return parse_rows(resp.json())
            if resp.status_code == 429:
                raise QuotaExceeded("Hourly quota used up. Run the pipeline again in an hour.")
            if resp.status_code in (401, 403):
                raise BotApiError(
                    f"HTTP {resp.status_code}: token is wrong, or the API product "
                    "is not subscribed/approved yet on portal.api.bot.or.th")
            if resp.status_code < 500:
                raise BotApiError(f"HTTP {resp.status_code}: {resp.text[:200]}")
            problem = f"HTTP {resp.status_code}"
        if attempt < MAX_ATTEMPTS:
            wait = 2 ** attempt
            log.warning("Attempt %d failed (%s), retrying in %ds", attempt, problem, wait)
            time.sleep(wait)
    raise BotApiError(f"Failed after {MAX_ATTEMPTS} attempts: {problem}")


def fetch_series(session, name: str, start: date, end: date) -> list[dict]:
    path, extra = ENDPOINTS[name]
    rows = []
    for chunk_start, chunk_end in date_chunks(start, end):
        params = {"start_period": chunk_start.isoformat(),
                  "end_period": chunk_end.isoformat(), **extra}
        log.info("BOT %s %s..%s", name, chunk_start, chunk_end)
        try:
            rows.extend(get_chunk(session, path, params))
        except QuotaExceeded:
            log.warning("Quota reached; keeping the %d rows fetched so far", len(rows))
            break
        time.sleep(PAUSE_SECONDS)
    return rows


def run(full_reload: bool = False) -> dict[str, Path]:
    """Returns {"fx": path, "interbank": path} for the raw JSON files written."""
    if not config.BOT_API_TOKEN:
        log.warning("BOT_API_TOKEN is empty in .env, skipping Bank of Thailand data")
        return {}

    session = requests.Session()
    session.headers.update({"Authorization": config.BOT_API_TOKEN,
                            "Accept": "application/json"})
    first_date = date.fromisoformat(config.START_DATE)
    today = date.today()
    written = {}
    for name in ENDPOINTS:
        watermark = None if full_reload else db.last_loaded_date(WATERMARK_TABLE[name])
        if name == "interbank" and watermark:
            # fact_interest_rate also holds the daily policy rate, which runs to today,
            # so ask the table for the last interbank row specifically.
            watermark = db.fetch_one(
                "SELECT max(d.full_date) FROM dw.fact_interest_rate f "
                "JOIN dw.dim_date d USING (date_key) "
                "JOIN dw.dim_rate_type r USING (rate_type_key) "
                "WHERE r.rate_code = 'INTERBANK_ON'")
        start = watermark - timedelta(days=config.LOOKBACK_DAYS) if watermark else first_date
        try:
            rows = fetch_series(session, name, start, today)
        except BotApiError as e:
            # One API product failing (e.g. not subscribed yet) should not throw away
            # the other series, so skip it and keep going.
            log.warning("Skipping BOT %s: %s", name, e)
            continue
        out = config.RAW_BOT_DIR / f"{name}_{datetime.now():%Y%m%d_%H%M%S}.json"
        out.write_text(json.dumps(rows, ensure_ascii=False), encoding="utf-8")
        log.info("Saved %d %s rows to %s", len(rows), name, out.name)
        written[name] = out
    return written
