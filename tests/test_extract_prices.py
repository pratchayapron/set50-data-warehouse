"""Tests for reshaping Yahoo Finance data into one row per stock per day."""
import numpy as np
import pandas as pd

from src.extract_prices import to_long_format


def make_wide():
    dates = pd.to_datetime(["2024-01-03", "2024-01-04"])
    fields = ["Open", "High", "Low", "Close", "Adj Close", "Volume"]
    columns = pd.MultiIndex.from_product([["PTT.BK", "KBANK.BK"], fields],
                                         names=["Ticker", "Price"])
    data = np.array([
        [35.5, 35.5, 35.0, 35.25, 28.77, 32190700, 134, 135, 134, 135, 109.1, 4784300],
        [35.25, 35.75, 35.0, 35.5, 28.98, 80609500, np.nan, np.nan, np.nan, np.nan, np.nan, np.nan],
    ])
    wide = pd.DataFrame(data, index=pd.Index(dates, name="Date"), columns=columns)
    return wide


def test_long_format_has_one_row_per_stock_per_day():
    long = to_long_format(make_wide())
    assert list(long.columns) == ["trade_date", "ticker", "open", "high", "low",
                                  "close", "adj_close", "volume"]
    # KBANK has no price on the second day, so that row is dropped
    assert len(long) == 3
    ptt = long[long["ticker"] == "PTT.BK"].sort_values("trade_date")
    assert ptt["close"].tolist() == [35.25, 35.5]


def test_empty_download_gives_empty_table():
    assert to_long_format(pd.DataFrame()).empty
