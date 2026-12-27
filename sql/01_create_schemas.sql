-- Three layers of the warehouse, one schema each.
--   staging : raw data of the current run, as it came from the source
--   dw      : cleaned star schema (facts + dimensions), keeps full history
--   mart    : views that answer the business questions, read by Power BI
CREATE SCHEMA IF NOT EXISTS staging;
CREATE SCHEMA IF NOT EXISTS dw;
CREATE SCHEMA IF NOT EXISTS mart;
