"""Extract: daily stock prices of the SET50 constituents from Yahoo Finance.

Yahoo lists Thai stocks with a ".BK" suffix, for example PTT -> PTT.BK.
The result is saved as a CSV file in data/raw/prices so it can be loaded
again later without calling Yahoo again.
"""
import logging
import time
from datetime import date, datetime, timedelta
from pathlib import Path

import pandas as pd
import yfinance as yf

from src import config, db

log = logging.getLogger(__name__)

BATCH_SIZE = 10            # tickers per request; small batches avoid rate limits
PAUSE_SECONDS = 2          # wait between batches
PRICE_COLUMNS = ["Open", "High", "Low", "Close", "Adj Close", "Volume"]


def read_symbols() -> list[str]:
    seed = pd.read_csv(config.SEED_DIR / "set50_constituents.csv")
    return seed["symbol"].tolist()


def symbols_already_loaded() -> set[str]:
    """Symbols that already have prices in the warehouse."""
    if not db.fetch_one("SELECT to_regclass('dw.fact_daily_price') IS NOT NULL"):
        return set()
    with db.connect() as conn:
        rows = conn.execute(
            "SELECT DISTINCT s.symbol FROM dw.fact_daily_price f "
            "JOIN dw.dim_stock s USING (stock_key)"
        ).fetchall()
    return {r[0] for r in rows}


def to_long_format(wide: pd.DataFrame) -> pd.DataFrame:
    """yfinance returns one column per (ticker, price field).
    Turn it into one row per (date, ticker), the shape of a database table."""
    if wide.empty:
        return pd.DataFrame(columns=["trade_date", "ticker", "open", "high", "low",
                                     "close", "adj_close", "volume"])
    long = wide.stack(level=0, future_stack=True).reset_index()
    long.columns = [str(c) for c in long.columns]
    long = long.rename(columns={
        "Date": "trade_date", "Ticker": "ticker", "Open": "open", "High": "high",
        "Low": "low", "Close": "close", "Adj Close": "adj_close", "Volume": "volume",
    })
    long = long[["trade_date", "ticker", "open", "high", "low", "close", "adj_close", "volume"]]
    long["trade_date"] = pd.to_datetime(long["trade_date"]).dt.date
    # Yahoo returns empty rows for days a stock did not trade (e.g. before listing).
    return long.dropna(subset=["close"])


def download(tickers: list[str], start: date) -> pd.DataFrame:
    frames = []
    for i in range(0, len(tickers), BATCH_SIZE):
        batch = tickers[i:i + BATCH_SIZE]
        log.info("Downloading %s from %s", ", ".join(batch), start)
        wide = yf.download(
            batch, start=start.isoformat(), auto_adjust=False, group_by="ticker",
            threads=False, progress=False,
        )
        frames.append(to_long_format(wide))
        time.sleep(PAUSE_SECONDS)
    return pd.concat(frames, ignore_index=True) if frames else to_long_format(pd.DataFrame())


def run(full_reload: bool = False) -> Path | None:
    symbols = read_symbols()
    first_date = date.fromisoformat(config.START_DATE)
    watermark = None if full_reload else db.last_loaded_date("dw.fact_daily_price")
    loaded = set() if full_reload else symbols_already_loaded()

    new_symbols = [s for s in symbols if s not in loaded]
    old_symbols = [s for s in symbols if s in loaded]

    parts = []
    if new_symbols:
        parts.append(download([s + ".BK" for s in new_symbols], first_date))
    if old_symbols and watermark:
        start = watermark - timedelta(days=config.LOOKBACK_DAYS)
        parts.append(download([s + ".BK" for s in old_symbols], start))

    if not parts:
        log.info("No tickers to download")
        return None
    prices = pd.concat(parts, ignore_index=True)
    missing = sorted(set(s + ".BK" for s in symbols) - set(prices["ticker"]))
    if missing:
        log.warning("No price data returned for: %s", ", ".join(missing))

    out = config.RAW_PRICES_DIR / f"prices_{datetime.now():%Y%m%d_%H%M%S}.csv"
    prices.to_csv(out, index=False)
    log.info("Saved %d price rows to %s", len(prices), out.name)
    return out
