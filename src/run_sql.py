"""Run the numbered SQL files in the sql/ folder, in order."""
import logging

from src import config, db

log = logging.getLogger(__name__)

SETUP_FILES = ["01_create_schemas.sql", "02_create_staging.sql", "03_create_dw.sql"]
TRANSFORM_FILES = ["04_load_dimensions.sql", "05_load_facts.sql",
                   "06_data_quality.sql", "07_mart_views.sql"]


def run_files(names: list[str]) -> None:
    for name in names:
        log.info("Running sql/%s", name)
        db.run_sql_file(config.SQL_DIR / name)


def print_summary() -> None:
    with db.connect() as conn:
        counts = conn.execute("""
            SELECT 'dim_stock', count(*) FROM dw.dim_stock UNION ALL
            SELECT 'fact_daily_price', count(*) FROM dw.fact_daily_price UNION ALL
            SELECT 'fact_fx_rate', count(*) FROM dw.fact_fx_rate UNION ALL
            SELECT 'fact_interest_rate', count(*) FROM dw.fact_interest_rate UNION ALL
            SELECT 'fact_policy_decision', count(*) FROM dw.fact_policy_decision
        """).fetchall()
        issues = conn.execute("""
            SELECT severity, check_name, issue_count, example
            FROM dw.dq_log
            WHERE run_id = (SELECT max(run_id) FROM dw.dq_log) AND issue_count > 0
            ORDER BY severity, check_name
        """).fetchall()
    log.info("Row counts: %s", ", ".join(f"{t}={n:,}" for t, n in counts))
    if not issues:
        log.info("Data quality: all checks passed")
    for severity, check, n, example in issues:
        log.warning("Data quality %s: %s (%d rows) e.g. %s", severity, check, n, example)
