-- Star schema: 4 dimension tables and 4 fact tables.

-- ---------- Dimensions ----------
CREATE TABLE IF NOT EXISTS dw.dim_date (
    date_key             integer PRIMARY KEY,          -- YYYYMMDD, e.g. 20260131
    full_date            date NOT NULL UNIQUE,
    year                 smallint NOT NULL,
    quarter              smallint NOT NULL,
    month                smallint NOT NULL,
    month_name           text NOT NULL,
    year_month           text NOT NULL,                 -- '2026-01'
    week_of_year         smallint NOT NULL,
    day_of_week          smallint NOT NULL,             -- 1 = Monday ... 7 = Sunday
    day_name             text NOT NULL,
    is_weekend           boolean NOT NULL,
    is_set_trading_day   boolean NOT NULL DEFAULT false,
    is_bot_business_day  boolean NOT NULL DEFAULT false
);

CREATE TABLE IF NOT EXISTS dw.dim_stock (
    stock_key         serial PRIMARY KEY,               -- surrogate key
    ticker            text NOT NULL UNIQUE,             -- 'PTT.BK' (Yahoo symbol)
    symbol            text NOT NULL,                    -- 'PTT'
    company_name      text,
    industry          text,
    sector            text,
    is_set50_current  boolean NOT NULL DEFAULT true,
    updated_at        timestamptz DEFAULT now()
);

CREATE TABLE IF NOT EXISTS dw.dim_currency (
    currency_key   serial PRIMARY KEY,
    currency_code  text NOT NULL UNIQUE,                -- 'USD'
    currency_name  text
);

CREATE TABLE IF NOT EXISTS dw.dim_rate_type (
    rate_type_key  serial PRIMARY KEY,
    rate_code      text NOT NULL UNIQUE,                -- 'POLICY', 'INTERBANK_ON'
    rate_name      text NOT NULL,
    source         text NOT NULL
);

-- ---------- Facts ----------
-- Grain: one stock on one SET trading day
CREATE TABLE IF NOT EXISTS dw.fact_daily_price (
    date_key      integer NOT NULL REFERENCES dw.dim_date,
    stock_key     integer NOT NULL REFERENCES dw.dim_stock,
    open_price    numeric(14,4),
    high_price    numeric(14,4),
    low_price     numeric(14,4),
    close_price   numeric(14,4) NOT NULL,
    adj_close     numeric(18,8) NOT NULL,               -- adjusted for dividends/splits
    volume        bigint,
    daily_return  numeric(14,10),                       -- adj_close / previous adj_close - 1
    log_return    numeric(14,10),
    loaded_at     timestamptz DEFAULT now(),
    PRIMARY KEY (date_key, stock_key)
);
CREATE INDEX IF NOT EXISTS ix_fact_daily_price_stock ON dw.fact_daily_price (stock_key, date_key);

-- Grain: one currency on one BOT business day
CREATE TABLE IF NOT EXISTS dw.fact_fx_rate (
    date_key          integer NOT NULL REFERENCES dw.dim_date,
    currency_key      integer NOT NULL REFERENCES dw.dim_currency,
    buying_sight      numeric(14,7),
    buying_transfer   numeric(14,7),
    selling           numeric(14,7),
    mid_rate          numeric(14,7) NOT NULL,            -- THB per unit; the unit is in dim_currency.currency_name (JPY is quoted per 100 yen)
    daily_change_pct  numeric(12,6),
    loaded_at         timestamptz DEFAULT now(),
    PRIMARY KEY (date_key, currency_key)
);
CREATE INDEX IF NOT EXISTS ix_fact_fx_rate_currency ON dw.fact_fx_rate (currency_key, date_key);

-- Grain: one rate type on one day
CREATE TABLE IF NOT EXISTS dw.fact_interest_rate (
    date_key       integer NOT NULL REFERENCES dw.dim_date,
    rate_type_key  integer NOT NULL REFERENCES dw.dim_rate_type,
    rate_pct       numeric(8,5) NOT NULL,
    loaded_at      timestamptz DEFAULT now(),
    PRIMARY KEY (date_key, rate_type_key)
);

-- Grain: one policy rate change announced by the MPC (event fact)
CREATE TABLE IF NOT EXISTS dw.fact_policy_decision (
    date_key           integer PRIMARY KEY REFERENCES dw.dim_date,
    previous_rate_pct  numeric(5,2),
    new_rate_pct       numeric(5,2) NOT NULL,
    change_bps         integer,
    decision           text CHECK (decision IN ('Baseline', 'Hike', 'Cut', 'Hold'))
);

-- Results of the data quality checks, one row per check per run
CREATE TABLE IF NOT EXISTS dw.dq_log (
    run_id       integer NOT NULL,
    run_at       timestamptz NOT NULL,
    check_name   text NOT NULL,
    severity     text NOT NULL,                         -- ERROR, WARN or INFO
    issue_count  integer NOT NULL,
    example      text,
    PRIMARY KEY (run_id, check_name)
);
