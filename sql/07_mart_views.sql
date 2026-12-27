-- Views that answer the business questions (BQ1-BQ7 in README.md).
-- Power BI imports these. Views hold no data of their own: they always show
-- the current content of the dw tables.
-- Returns are decimals: 0.05 means +5%.

DROP VIEW IF EXISTS mart.vw_fx_sector_correlation, mart.vw_fx_sector_daily,
    mart.vw_policy_event_window, mart.vw_risk_return, mart.vw_sector_monthly_return,
    mart.vw_rolling_volatility, mart.vw_sector_daily, mart.vw_market_daily,
    mart.vw_stock_daily CASCADE;

-- BQ7: one row per stock per day, with 50/200-day moving averages
CREATE VIEW mart.vw_stock_daily AS
SELECT f.date_key, d.full_date, s.stock_key, s.symbol, s.company_name, s.industry, s.sector,
       f.open_price, f.high_price, f.low_price, f.close_price, f.adj_close, f.volume,
       f.daily_return,
       CASE WHEN row_number() OVER w >= 50
            THEN avg(f.close_price) OVER (w ROWS BETWEEN 49 PRECEDING AND CURRENT ROW) END AS ma50,
       CASE WHEN row_number() OVER w >= 200
            THEN avg(f.close_price) OVER (w ROWS BETWEEN 199 PRECEDING AND CURRENT ROW) END AS ma200
FROM dw.fact_daily_price f
JOIN dw.dim_stock s USING (stock_key)
JOIN dw.dim_date d USING (date_key)
WINDOW w AS (PARTITION BY f.stock_key ORDER BY f.date_key);

-- BQ6: an equal-weighted SET50 index calculated here (Yahoo has no history
-- for the official SET/SET50 indexes). Each day = average return of the current
-- SET50 stocks, so every stock counts the same regardless of its size.
CREATE VIEW mart.vw_market_daily AS
WITH daily AS (
    SELECT f.date_key, avg(f.daily_return) AS ew_return, count(*) AS stocks_count
    FROM dw.fact_daily_price f
    JOIN dw.dim_stock s USING (stock_key)
    WHERE s.is_set50_current AND f.daily_return IS NOT NULL
    GROUP BY f.date_key
)
SELECT dl.date_key, d.full_date, dl.ew_return, dl.stocks_count,
       (100 * exp(sum(ln(1 + dl.ew_return)) OVER (ORDER BY dl.date_key)))::numeric AS ew_index,
       CASE WHEN row_number() OVER (ORDER BY dl.date_key) >= 30
            THEN stddev_samp(dl.ew_return) OVER (ORDER BY dl.date_key ROWS BETWEEN 29 PRECEDING AND CURRENT ROW)
                 * sqrt(252) END::numeric AS vol_30d_annualized
FROM daily dl
JOIN dw.dim_date d USING (date_key);

-- BQ1/BQ6: the same idea per sector
CREATE VIEW mart.vw_sector_daily AS
WITH daily AS (
    SELECT s.sector, f.date_key, avg(f.daily_return) AS sector_return, count(*) AS stocks_count
    FROM dw.fact_daily_price f
    JOIN dw.dim_stock s USING (stock_key)
    WHERE s.is_set50_current AND f.daily_return IS NOT NULL
    GROUP BY s.sector, f.date_key
)
SELECT dl.sector, dl.date_key, d.full_date, dl.sector_return, dl.stocks_count,
       (100 * exp(sum(ln(1 + dl.sector_return)) OVER w))::numeric AS sector_index,
       CASE WHEN row_number() OVER w >= 30
            THEN stddev_samp(dl.sector_return) OVER (w ROWS BETWEEN 29 PRECEDING AND CURRENT ROW)
                 * sqrt(252) END::numeric AS vol_30d_annualized
FROM daily dl
JOIN dw.dim_date d USING (date_key)
WINDOW w AS (PARTITION BY dl.sector ORDER BY dl.date_key);

-- BQ6: 30-day volatility of the market and of every sector, in one long table
CREATE VIEW mart.vw_rolling_volatility AS
SELECT date_key, full_date, 'SET50 (equal-weighted)' AS series, vol_30d_annualized
FROM mart.vw_market_daily
UNION ALL
SELECT date_key, full_date, sector, vol_30d_annualized
FROM mart.vw_sector_daily;

-- BQ1: monthly return per sector (daily returns compounded within the month)
CREATE VIEW mart.vw_sector_monthly_return AS
SELECT sd.sector,
       d.year_month,
       min(d.full_date) AS first_trading_day,
       min(sd.date_key) AS date_key,
       (exp(sum(ln(1 + sd.sector_return))) - 1)::numeric AS monthly_return,
       count(*) AS trading_days
FROM mart.vw_sector_daily sd
JOIN dw.dim_date d USING (date_key)
GROUP BY sd.sector, d.year_month;

-- BQ2/BQ3: risk and return of each stock over its whole history in the warehouse
CREATE VIEW mart.vw_risk_return AS
WITH base AS (
    SELECT f.stock_key, d.full_date, f.adj_close, f.daily_return, f.log_return
    FROM dw.fact_daily_price f
    JOIN dw.dim_date d USING (date_key)
    WHERE f.volume > 0
),
stats AS (
    SELECT stock_key,
           min(full_date) AS first_date,
           max(full_date) AS last_date,
           count(daily_return) AS return_days,
           (exp(avg(log_return) * 252) - 1)::numeric AS annualized_return,
           (stddev_samp(daily_return) * sqrt(252))::numeric AS annualized_volatility
    FROM base
    GROUP BY stock_key
),
running AS (
    SELECT stock_key, full_date, adj_close,
           max(adj_close) OVER (PARTITION BY stock_key ORDER BY full_date) AS running_peak
    FROM base
),
trough AS (
    -- the day with the deepest fall below the previous peak
    SELECT DISTINCT ON (stock_key)
           stock_key, full_date AS trough_date, running_peak AS peak_price,
           adj_close / running_peak - 1 AS max_drawdown
    FROM running
    ORDER BY stock_key, adj_close / running_peak, full_date
)
SELECT s.stock_key, s.symbol, s.company_name, s.industry, s.sector,
       st.first_date, st.last_date, st.return_days,
       st.annualized_return,
       st.annualized_volatility,
       rf.avg_policy_rate,
       (st.annualized_return - rf.avg_policy_rate) / NULLIF(st.annualized_volatility, 0) AS sharpe_ratio,
       t.max_drawdown,
       pk.peak_date,
       t.trough_date,
       rec.recovery_date,
       rec.recovery_date - t.trough_date AS days_to_recover   -- NULL = not recovered yet
FROM stats st
JOIN dw.dim_stock s USING (stock_key)
JOIN trough t USING (stock_key)
CROSS JOIN LATERAL (
    -- risk-free rate = average policy rate over the same period
    SELECT avg(i.rate_pct) / 100 AS avg_policy_rate
    FROM dw.fact_interest_rate i
    JOIN dw.dim_rate_type r USING (rate_type_key)
    JOIN dw.dim_date d USING (date_key)
    WHERE r.rate_code = 'POLICY' AND d.full_date BETWEEN st.first_date AND st.last_date
) rf
CROSS JOIN LATERAL (
    SELECT max(b.full_date) AS peak_date FROM base b
    WHERE b.stock_key = st.stock_key AND b.full_date <= t.trough_date AND b.adj_close = t.peak_price
) pk
CROSS JOIN LATERAL (
    SELECT min(b.full_date) AS recovery_date FROM base b
    WHERE b.stock_key = st.stock_key AND b.full_date > t.trough_date AND b.adj_close >= t.peak_price
) rec
WHERE s.is_set50_current;

-- BQ4: how each sector moved after a policy rate change.
-- Base = close of the last trading day BEFORE the announcement.
-- Window of 5 or 20 trading days, counting the announcement day as day 1.
CREATE VIEW mart.vw_policy_event_window AS
WITH td AS (
    SELECT date_key, full_date, row_number() OVER (ORDER BY date_key) AS tn
    FROM dw.dim_date
    WHERE is_set_trading_day
),
events AS (
    SELECT p.date_key AS event_date_key, d.full_date AS event_date, p.decision,
           p.change_bps, p.previous_rate_pct, p.new_rate_pct,
           (SELECT min(td.tn) FROM td WHERE td.full_date >= d.full_date) AS t0
    FROM dw.fact_policy_decision p
    JOIN dw.dim_date d USING (date_key)
    WHERE p.decision IN ('Hike', 'Cut')
),
prices AS (
    SELECT f.stock_key, s.sector, td.tn, f.adj_close
    FROM dw.fact_daily_price f
    JOIN td USING (date_key)
    JOIN dw.dim_stock s USING (stock_key)
    WHERE s.is_set50_current
)
SELECT e.event_date_key AS date_key, e.event_date, e.decision, e.change_bps,
       e.previous_rate_pct, e.new_rate_pct,
       h.days AS window_days,
       coalesce(pb.sector, 'All SET50 stocks') AS sector,
       avg(pe.adj_close / pb.adj_close - 1) AS window_return,
       count(*) AS stocks_count
FROM events e
CROSS JOIN (VALUES (5), (20)) AS h(days)
JOIN prices pb ON pb.tn = e.t0 - 1
JOIN prices pe ON pe.stock_key = pb.stock_key AND pe.tn = e.t0 + h.days - 1
GROUP BY GROUPING SETS (
    (e.event_date_key, e.event_date, e.decision, e.change_bps, e.previous_rate_pct, e.new_rate_pct, h.days, pb.sector),
    (e.event_date_key, e.event_date, e.decision, e.change_bps, e.previous_rate_pct, e.new_rate_pct, h.days)
);

-- BQ5: sector return next to the USD/THB change on the same day.
-- USD/THB going up means the baht got weaker.
CREATE VIEW mart.vw_fx_sector_daily AS
SELECT sd.date_key, sd.full_date, sd.sector, sd.sector_return,
       x.mid_rate AS usdthb,
       x.daily_change_pct / 100 AS usdthb_change
FROM mart.vw_sector_daily sd
JOIN dw.fact_fx_rate x ON x.date_key = sd.date_key
JOIN dw.dim_currency c ON c.currency_key = x.currency_key AND c.currency_code = 'USD'
WHERE x.daily_change_pct IS NOT NULL;

CREATE VIEW mart.vw_fx_sector_correlation AS
SELECT sector,
       corr(sector_return, usdthb_change)::numeric AS correlation,
       regr_slope(sector_return, usdthb_change)::numeric AS beta_to_usdthb,
       count(*) AS days
FROM mart.vw_fx_sector_daily
GROUP BY sector;
