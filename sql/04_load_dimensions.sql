-- Fill or refresh the dimension tables. Safe to run many times (idempotent).

-- dim_date: one row per calendar day, 2020-01-01 to the end of next year
INSERT INTO dw.dim_date (date_key, full_date, year, quarter, month, month_name, year_month,
                         week_of_year, day_of_week, day_name, is_weekend)
SELECT to_char(d, 'YYYYMMDD')::int,
       d::date,
       extract(year FROM d),
       extract(quarter FROM d),
       extract(month FROM d),
       to_char(d, 'Mon'),
       to_char(d, 'YYYY-MM'),
       extract(week FROM d),
       extract(isodow FROM d),
       to_char(d, 'Dy'),
       extract(isodow FROM d) IN (6, 7)
FROM generate_series(date '2020-01-01',
                     (date_trunc('year', current_date) + interval '2 years' - interval '1 day')::date,
                     interval '1 day') AS d
ON CONFLICT (date_key) DO NOTHING;

-- dim_stock: upsert from the SET50 seed file (SCD Type 1: overwrite old values)
INSERT INTO dw.dim_stock (ticker, symbol, company_name, industry, sector, is_set50_current)
SELECT DISTINCT trim(symbol) || '.BK', trim(symbol), trim(company_name), trim(industry), trim(sector), true
FROM staging.set50_constituents
ON CONFLICT (ticker) DO UPDATE
SET company_name = EXCLUDED.company_name,
    industry = EXCLUDED.industry,
    sector = EXCLUDED.sector,
    is_set50_current = true,
    updated_at = now();

-- A stock that left the SET50 list keeps its history but is flagged
UPDATE dw.dim_stock s
SET is_set50_current = false, updated_at = now()
WHERE EXISTS (SELECT 1 FROM staging.set50_constituents)
  AND s.ticker NOT IN (SELECT trim(symbol) || '.BK' FROM staging.set50_constituents);

-- dim_currency: the four currencies in scope. Add a code here to track more.
INSERT INTO dw.dim_currency (currency_code, currency_name)
SELECT DISTINCT ON (trim(currency_id)) trim(currency_id), trim(currency_name_eng)
FROM staging.fx_rates
WHERE trim(currency_id) IN ('USD', 'EUR', 'JPY', 'CNY')
ORDER BY trim(currency_id), period DESC
ON CONFLICT (currency_code) DO UPDATE SET currency_name = EXCLUDED.currency_name;

-- dim_rate_type: fixed list
INSERT INTO dw.dim_rate_type (rate_code, rate_name, source) VALUES
    ('POLICY', 'Policy interest rate (1-day repurchase rate)', 'Bank of Thailand MPC decisions (seed file)'),
    ('INTERBANK_ON', 'Interbank overnight rate, weighted average', 'BOT API Stat-InterbankTransactionRate')
ON CONFLICT (rate_code) DO NOTHING;
