-- Data quality checks. Each check writes one row to dw.dq_log with how many
-- rows failed and one example, so problems are visible instead of silent.
-- Severity: ERROR = data is wrong, WARN = needs a look, INFO = known limitation.

CREATE TEMP TABLE dq_run AS
SELECT coalesce(max(run_id), 0) + 1 AS run_id, now() AS run_at FROM dw.dq_log;

-- 1. Staged price rows that were rejected (price <= 0 or unknown ticker)
INSERT INTO dw.dq_log
SELECT (SELECT run_id FROM dq_run), (SELECT run_at FROM dq_run),
       'staging_price_rejected', 'ERROR', count(*), min(p.ticker || ' ' || p.trade_date)
FROM staging.stock_prices p
LEFT JOIN dw.dim_stock s ON s.ticker = p.ticker
WHERE s.stock_key IS NULL OR NOT (p.close > 0 AND p.adj_close > 0);

-- 2. High price lower than low price
INSERT INTO dw.dq_log
SELECT (SELECT run_id FROM dq_run), (SELECT run_at FROM dq_run),
       'price_high_below_low', 'ERROR', count(*), min(s.symbol || ' ' || d.full_date)
FROM dw.fact_daily_price f
JOIN dw.dim_stock s USING (stock_key) JOIN dw.dim_date d USING (date_key)
WHERE f.high_price < f.low_price;

-- 3. Close price outside the day's high-low range
INSERT INTO dw.dq_log
SELECT (SELECT run_id FROM dq_run), (SELECT run_at FROM dq_run),
       'price_close_outside_range', 'WARN', count(*), min(s.symbol || ' ' || d.full_date)
FROM dw.fact_daily_price f
JOIN dw.dim_stock s USING (stock_key) JOIN dw.dim_date d USING (date_key)
WHERE f.close_price > f.high_price + 0.0001 OR f.close_price < f.low_price - 0.0001;

-- 4. Price jumps above the SET daily limit of 30%: a corporate action, not trading.
--    05_load_facts.sql leaves their daily_return empty; this check lists them.
INSERT INTO dw.dq_log
SELECT (SELECT run_id FROM dq_run), (SELECT run_at FROM dq_run),
       'jump_over_30pct_return_removed', 'INFO', count(*),
       string_agg(symbol || ' ' || full_date || ' ' || round(r * 100, 1) || '%', ', ' ORDER BY full_date)
FROM (
    SELECT s.symbol, d.full_date,
           f.adj_close / lag(f.adj_close) OVER (PARTITION BY f.stock_key ORDER BY f.date_key) - 1 AS r
    FROM dw.fact_daily_price f
    JOIN dw.dim_stock s USING (stock_key) JOIN dw.dim_date d USING (date_key)
    WHERE f.volume > 0
) t
WHERE abs(r) > 0.30;

-- 5. Days with zero volume: a suspension, or a day Yahoo filled with the previous
--    price. These days get no return. Example = the 5 stocks with the most such days.
CREATE TEMP TABLE zero_vol AS
SELECT s.symbol, count(*) AS n
FROM dw.fact_daily_price f JOIN dw.dim_stock s USING (stock_key)
WHERE f.volume = 0
GROUP BY s.symbol;

INSERT INTO dw.dq_log
SELECT (SELECT run_id FROM dq_run), (SELECT run_at FROM dq_run),
       'zero_volume_days', 'INFO', coalesce((SELECT sum(n) FROM zero_vol), 0),
       (SELECT string_agg(symbol || ' ' || n || ' days', ', ' ORDER BY n DESC)
        FROM (SELECT symbol, n FROM zero_vol ORDER BY n DESC LIMIT 5) top5);

DROP TABLE zero_vol;

-- 6. Current SET50 stocks whose latest price is more than 7 days older than the market's
INSERT INTO dw.dq_log
SELECT (SELECT run_id FROM dq_run), (SELECT run_at FROM dq_run),
       'stale_ticker', 'WARN', count(*),
       string_agg(symbol || ' last ' || last_date, ', ')
FROM (
    SELECT s.symbol, max(d.full_date) AS last_date
    FROM dw.fact_daily_price f
    JOIN dw.dim_stock s USING (stock_key) JOIN dw.dim_date d USING (date_key)
    WHERE s.is_set50_current
    GROUP BY s.symbol
) t
WHERE last_date < (SELECT max(d.full_date) FROM dw.fact_daily_price f JOIN dw.dim_date d USING (date_key)) - 7;

-- 6b. Gaps of more than 14 days between two traded days of the same stock (data missing at the source)
INSERT INTO dw.dq_log
SELECT (SELECT run_id FROM dq_run), (SELECT run_at FROM dq_run),
       'price_gap_over_14_days', 'WARN', count(*),
       string_agg(symbol || ' ' || prev_date || ' to ' || full_date, ', ' ORDER BY full_date)
FROM (
    SELECT s.symbol, d.full_date,
           lag(d.full_date) OVER (PARTITION BY f.stock_key ORDER BY f.date_key) AS prev_date
    FROM dw.fact_daily_price f
    JOIN dw.dim_stock s USING (stock_key) JOIN dw.dim_date d USING (date_key)
    WHERE f.volume > 0
) t
WHERE full_date - prev_date > 14;

-- 7. Current SET50 stocks with a shorter history than the others (new listing or new ticker)
INSERT INTO dw.dq_log
SELECT (SELECT run_id FROM dq_run), (SELECT run_at FROM dq_run),
       'short_history', 'INFO', count(*),
       string_agg(symbol || ' from ' || first_date, ', ')
FROM (
    SELECT s.symbol, min(d.full_date) AS first_date
    FROM dw.fact_daily_price f
    JOIN dw.dim_stock s USING (stock_key) JOIN dw.dim_date d USING (date_key)
    WHERE s.is_set50_current
    GROUP BY s.symbol
) t
WHERE first_date > (SELECT min(d.full_date) FROM dw.fact_daily_price f JOIN dw.dim_date d USING (date_key)) + 30;

-- 8. SET trading days with no USD/THB rate (holidays differ between SET and BOT)
INSERT INTO dw.dq_log
SELECT (SELECT run_id FROM dq_run), (SELECT run_at FROM dq_run),
       'trading_day_without_usd_rate', 'INFO', count(*), min(d.full_date)::text
FROM dw.dim_date d
WHERE d.is_set_trading_day
  AND EXISTS (SELECT 1 FROM dw.fact_fx_rate)
  AND d.full_date BETWEEN (SELECT min(dd.full_date) FROM dw.fact_fx_rate x JOIN dw.dim_date dd USING (date_key))
                      AND (SELECT max(dd.full_date) FROM dw.fact_fx_rate x JOIN dw.dim_date dd USING (date_key))
  AND NOT EXISTS (SELECT 1 FROM dw.fact_fx_rate x JOIN dw.dim_currency c USING (currency_key)
                  WHERE x.date_key = d.date_key AND c.currency_code = 'USD');

-- 9. Exchange rate moves above 3% in one day
INSERT INTO dw.dq_log
SELECT (SELECT run_id FROM dq_run), (SELECT run_at FROM dq_run),
       'fx_daily_move_over_3pct', 'WARN', count(*),
       min(c.currency_code || ' ' || d.full_date || ' ' || round(x.daily_change_pct, 2) || '%')
FROM dw.fact_fx_rate x
JOIN dw.dim_currency c USING (currency_key) JOIN dw.dim_date d USING (date_key)
WHERE abs(x.daily_change_pct) > 3;

DROP TABLE dq_run;
