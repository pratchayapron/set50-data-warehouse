-- Move cleaned rows from staging into the fact tables.
-- INSERT ... ON CONFLICT DO UPDATE ("upsert") makes every step safe to re-run:
-- a row that already exists is updated instead of duplicated.

-- ============ fact_daily_price ============
INSERT INTO dw.fact_daily_price AS f
       (date_key, stock_key, open_price, high_price, low_price, close_price, adj_close, volume)
SELECT to_char(p.trade_date::date, 'YYYYMMDD')::int,
       s.stock_key,
       p.open, p.high, p.low, p.close, p.adj_close,
       round(p.volume)::bigint
FROM (
    -- if the same ticker/date appears twice in staging, keep the newest file's row
    SELECT DISTINCT ON (ticker, trade_date) *
    FROM staging.stock_prices
    ORDER BY ticker, trade_date, source_file DESC
) p
JOIN dw.dim_stock s ON s.ticker = p.ticker
WHERE p.close > 0 AND p.adj_close > 0           -- invalid prices are reported in 06_data_quality.sql
ON CONFLICT (date_key, stock_key) DO UPDATE
SET open_price = EXCLUDED.open_price,
    high_price = EXCLUDED.high_price,
    low_price = EXCLUDED.low_price,
    close_price = EXCLUDED.close_price,
    adj_close = EXCLUDED.adj_close,
    volume = EXCLUDED.volume,
    loaded_at = now();

-- Daily return = today's adjusted close / previous traded day's adjusted close - 1.
-- Days with zero volume (e.g. a trading suspension) get no return, so a frozen
-- price does not look like a calm, zero-risk stock. A return across a gap of more
-- than 14 days (missing data at the source) is not a daily return either.
-- Only rows from the first staged date onward are recalculated.
WITH since AS (
    SELECT to_char(min(trade_date::date), 'YYYYMMDD')::int AS date_key FROM staging.stock_prices
),
traded AS (
    SELECT date_key, stock_key,
           adj_close / lag(adj_close) OVER w - 1 AS r,
           ln(adj_close / lag(adj_close) OVER w)  AS lr,
           to_date(date_key::text, 'YYYYMMDD')
             - to_date((lag(date_key) OVER w)::text, 'YYYYMMDD') AS gap_days
    FROM dw.fact_daily_price
    WHERE volume > 0
    WINDOW w AS (PARTITION BY stock_key ORDER BY date_key)
)
UPDATE dw.fact_daily_price f
SET daily_return = CASE WHEN t.gap_days <= 14 THEN t.r END,
    log_return = CASE WHEN t.gap_days <= 14 THEN t.lr END
FROM traded t, since
WHERE t.date_key = f.date_key
  AND t.stock_key = f.stock_key
  AND f.date_key >= since.date_key;

UPDATE dw.fact_daily_price
SET daily_return = NULL, log_return = NULL
WHERE volume = 0 AND daily_return IS NOT NULL;

-- SET limits a stock's daily move to +/-30%. A bigger jump in the data comes from a
-- corporate action (merger, share swap, relisting), not from trading, so it is
-- not counted as a return. 06_data_quality.sql lists these days.
UPDATE dw.fact_daily_price
SET daily_return = NULL, log_return = NULL
WHERE abs(daily_return) > 0.30;

-- ============ fact_fx_rate ============
INSERT INTO dw.fact_fx_rate AS f
       (date_key, currency_key, buying_sight, buying_transfer, selling, mid_rate)
SELECT DISTINCT ON (c.currency_key, x.period)
       to_char(x.period::date, 'YYYYMMDD')::int,
       c.currency_key,
       NULLIF(trim(x.buying_sight), '')::numeric,
       NULLIF(trim(x.buying_transfer), '')::numeric,
       NULLIF(trim(x.selling), '')::numeric,
       NULLIF(trim(x.mid_rate), '')::numeric
FROM staging.fx_rates x
JOIN dw.dim_currency c ON c.currency_code = trim(x.currency_id)
WHERE NULLIF(trim(x.period), '') IS NOT NULL
  AND NULLIF(trim(x.mid_rate), '') IS NOT NULL
ORDER BY c.currency_key, x.period, x.source_file DESC
ON CONFLICT (date_key, currency_key) DO UPDATE
SET buying_sight = EXCLUDED.buying_sight,
    buying_transfer = EXCLUDED.buying_transfer,
    selling = EXCLUDED.selling,
    mid_rate = EXCLUDED.mid_rate,
    loaded_at = now();

WITH chg AS (
    SELECT date_key, currency_key,
           (mid_rate / lag(mid_rate) OVER (PARTITION BY currency_key ORDER BY date_key) - 1) * 100 AS pct
    FROM dw.fact_fx_rate
)
UPDATE dw.fact_fx_rate f
SET daily_change_pct = chg.pct
FROM chg
WHERE f.date_key = chg.date_key AND f.currency_key = chg.currency_key
  AND f.daily_change_pct IS DISTINCT FROM chg.pct;

-- ============ fact_interest_rate: interbank overnight rate ============
INSERT INTO dw.fact_interest_rate (date_key, rate_type_key, rate_pct)
SELECT DISTINCT ON (i.period)
       to_char(i.period::date, 'YYYYMMDD')::int,
       r.rate_type_key,
       NULLIF(trim(i.weighted_average_interest_rate), '')::numeric
FROM staging.interbank_rates i
JOIN dw.dim_rate_type r ON r.rate_code = 'INTERBANK_ON'
WHERE trim(i.term_type_name_eng) = 'O/N'
  AND NULLIF(trim(i.period), '') IS NOT NULL
  AND NULLIF(trim(i.weighted_average_interest_rate), '') IS NOT NULL
ORDER BY i.period, i.source_file DESC
ON CONFLICT (date_key, rate_type_key) DO UPDATE
SET rate_pct = EXCLUDED.rate_pct, loaded_at = now();

-- ============ fact_policy_decision ============
INSERT INTO dw.fact_policy_decision (date_key, previous_rate_pct, new_rate_pct, change_bps, decision)
SELECT to_char(announce_date::date, 'YYYYMMDD')::int,
       prev_rate,
       new_rate_pct,
       round((new_rate_pct - prev_rate) * 100)::int,
       CASE WHEN prev_rate IS NULL THEN 'Baseline'
            WHEN new_rate_pct > prev_rate THEN 'Hike'
            WHEN new_rate_pct < prev_rate THEN 'Cut'
            ELSE 'Hold' END
FROM (
    SELECT announce_date, new_rate_pct,
           lag(new_rate_pct) OVER (ORDER BY announce_date::date) AS prev_rate
    FROM staging.policy_rate_decisions
) d
ON CONFLICT (date_key) DO UPDATE
SET previous_rate_pct = EXCLUDED.previous_rate_pct,
    new_rate_pct = EXCLUDED.new_rate_pct,
    change_bps = EXCLUDED.change_bps,
    decision = EXCLUDED.decision;

-- ============ fact_interest_rate: daily policy rate ============
-- The policy rate only changes on decision days, so every day takes the rate of
-- the latest decision on or before it ("forward fill").
INSERT INTO dw.fact_interest_rate (date_key, rate_type_key, rate_pct)
SELECT d.date_key,
       r.rate_type_key,
       (SELECT p.new_rate_pct
        FROM dw.fact_policy_decision p
        WHERE p.date_key <= d.date_key
        ORDER BY p.date_key DESC
        LIMIT 1)
FROM dw.dim_date d
JOIN dw.dim_rate_type r ON r.rate_code = 'POLICY'
WHERE d.date_key >= (SELECT min(date_key) FROM dw.fact_policy_decision)
  AND d.full_date <= current_date
ON CONFLICT (date_key, rate_type_key) DO UPDATE
SET rate_pct = EXCLUDED.rate_pct, loaded_at = now();

-- ============ dim_date flags ============
UPDATE dw.dim_date d
SET is_set_trading_day = EXISTS (SELECT 1 FROM dw.fact_daily_price f
                                 WHERE f.date_key = d.date_key AND f.volume > 0),
    is_bot_business_day = EXISTS (SELECT 1 FROM dw.fact_fx_rate x
                                  WHERE x.date_key = d.date_key);
