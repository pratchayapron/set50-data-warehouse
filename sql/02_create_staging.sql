-- Staging tables mirror the source files. Dates and BOT values stay as text
-- here on purpose: converting and cleaning them is the job of the SQL steps.

CREATE TABLE IF NOT EXISTS staging.stock_prices (
    trade_date   text,
    ticker       text,
    open         double precision,
    high         double precision,
    low          double precision,
    close        double precision,
    adj_close    double precision,
    volume       double precision,
    source_file  text,
    loaded_at    timestamptz DEFAULT now()
);

CREATE TABLE IF NOT EXISTS staging.fx_rates (
    period             text,
    currency_id        text,
    currency_name_eng  text,
    buying_sight       text,
    buying_transfer    text,
    selling            text,
    mid_rate           text,
    source_file        text,
    loaded_at          timestamptz DEFAULT now()
);

CREATE TABLE IF NOT EXISTS staging.interbank_rates (
    period                          text,
    term_type_name_eng              text,
    min_interest_rate               text,
    max_interest_rate               text,
    mode_interest_rate              text,
    weighted_average_interest_rate  text,
    source_file                     text,
    loaded_at                       timestamptz DEFAULT now()
);

CREATE TABLE IF NOT EXISTS staging.set50_constituents (
    symbol        text,
    company_name  text,
    industry      text,
    sector        text,
    source_file   text,
    loaded_at     timestamptz DEFAULT now()
);

CREATE TABLE IF NOT EXISTS staging.policy_rate_decisions (
    announce_date  text,
    new_rate_pct   double precision,
    source_file    text,
    loaded_at      timestamptz DEFAULT now()
);
