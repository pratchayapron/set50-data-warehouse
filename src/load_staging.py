"""Load: copy raw files and seed files into the staging schema as they are.

Staging is emptied at the start of every run, so it only ever holds the data
of the current run. The permanent history lives in the dw schema.
"""
import json
import logging
from pathlib import Path

import pandas as pd

from src import config, db

log = logging.getLogger(__name__)

STAGING_TABLES = ["stock_prices", "fx_rates", "interbank_rates",
                  "set50_constituents", "policy_rate_decisions"]


def truncate_staging() -> None:
    with db.connect() as conn:
        for table in STAGING_TABLES:
            conn.execute(f"TRUNCATE staging.{table}")


def append(df: pd.DataFrame, table: str, source_file: str) -> int:
    if df.empty:
        return 0
    df = df.copy()
    df["source_file"] = source_file
    df.to_sql(table, db.get_engine(), schema="staging", if_exists="append",
              index=False, method="multi", chunksize=2000)
    return len(df)


def load_seeds() -> None:
    seed = config.SEED_DIR
    n = append(pd.read_csv(seed / "set50_constituents.csv"), "set50_constituents",
               "set50_constituents.csv")
    m = append(pd.read_csv(seed / "policy_rate_decisions.csv"), "policy_rate_decisions",
               "policy_rate_decisions.csv")
    log.info("Staged %d constituents and %d policy rate decisions", n, m)


def load_prices(path: Path | None) -> None:
    if path is None:
        return
    df = pd.read_csv(path)
    log.info("Staged %d price rows", append(df, "stock_prices", path.name))


FX_COLUMNS = ["period", "currency_id", "currency_name_eng", "buying_sight",
              "buying_transfer", "selling", "mid_rate"]
INTERBANK_COLUMNS = ["period", "term_type_name_eng", "min_interest_rate",
                     "max_interest_rate", "mode_interest_rate",
                     "weighted_average_interest_rate"]


def load_bot(paths: dict[str, Path]) -> None:
    for name, table, columns in (("fx", "fx_rates", FX_COLUMNS),
                                 ("interbank", "interbank_rates", INTERBANK_COLUMNS)):
        path = paths.get(name)
        if path is None:
            continue
        rows = json.loads(path.read_text(encoding="utf-8"))
        # Keep every value as text here; cleaning and casting happens in SQL.
        df = pd.DataFrame(rows, columns=columns).astype("string")
        log.info("Staged %d %s rows", append(df, table, path.name), name)


def latest_file(folder: Path, pattern: str) -> Path | None:
    files = sorted(folder.glob(pattern))
    return files[-1] if files else None
