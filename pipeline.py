"""Run the whole ELT pipeline with one command:

    python pipeline.py            # incremental: only new data since the last run
    python pipeline.py --full     # reload everything from START_DATE
    python pipeline.py --skip-bot # stock prices only
    python pipeline.py --sql-only # re-run the SQL transforms on what is in staging
"""
import argparse
import logging
import sys

from src import config, extract_bot, extract_prices, load_staging, run_sql


def setup_logging() -> None:
    logging.basicConfig(
        level=logging.INFO,
        format="%(asctime)s %(levelname)-7s %(name)s: %(message)s",
        handlers=[logging.StreamHandler(sys.stdout),
                  logging.FileHandler(config.LOG_DIR / "pipeline.log", encoding="utf-8")],
    )


def main() -> None:
    parser = argparse.ArgumentParser(description="SET50 data warehouse pipeline")
    parser.add_argument("--full", action="store_true", help="reload all history")
    parser.add_argument("--skip-prices", action="store_true", help="do not call Yahoo Finance")
    parser.add_argument("--skip-bot", action="store_true", help="do not call the BOT API")
    parser.add_argument("--sql-only", action="store_true", help="only run SQL steps 04-07")
    args = parser.parse_args()
    setup_logging()
    log = logging.getLogger("pipeline")

    log.info("Step 1/4: create schemas and tables (if missing)")
    run_sql.run_files(run_sql.SETUP_FILES)

    if not args.sql_only:
        log.info("Step 2/4: extract from sources")
        price_file = None if args.skip_prices else extract_prices.run(args.full)
        bot_files = {} if args.skip_bot else extract_bot.run(args.full)

        log.info("Step 3/4: load raw data into staging")
        load_staging.truncate_staging()
        load_staging.load_seeds()
        load_staging.load_prices(price_file)
        load_staging.load_bot(bot_files)

    log.info("Step 4/4: transform in SQL (dimensions, facts, data quality, mart views)")
    run_sql.run_files(run_sql.TRANSFORM_FILES)
    run_sql.print_summary()
    log.info("Done. Open Power BI and press Refresh.")


if __name__ == "__main__":
    main()
