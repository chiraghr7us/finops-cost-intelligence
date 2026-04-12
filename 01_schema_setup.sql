-- ============================================================
-- FinOps Cost Intelligence Platform
-- Phase 1: Star Schema Setup
-- Builds dim_account, dim_service, dim_date, and fact_cost
-- from the raw cur_line_items staging table, then validates
-- referential integrity between raw and modeled layers.
-- ============================================================

-- Using correct context
USE WAREHOUSE finops_wh;
USE DATABASE finops_db;
USE SCHEMA raw;

-- Checking initial stats of raw data before modeling
SELECT COUNT(*) AS total_rows,
       MIN(usage_date) AS earliest,
       MAX(usage_date) AS latest,
       COUNT(DISTINCT account_id) AS accounts,
       COUNT(DISTINCT product_code) AS services,
       SUM(unblended_cost) AS total_cost
FROM cur_line_items;

-- ------------------------------------------------------------
-- Dimension tables
-- ------------------------------------------------------------

-- Account dimension
CREATE OR REPLACE TABLE dim_account AS
SELECT
    ROW_NUMBER() OVER (ORDER BY account_id) AS account_key,
    account_id
FROM (SELECT DISTINCT account_id FROM cur_line_items);

-- Service dimension
CREATE OR REPLACE TABLE dim_service AS
SELECT
    ROW_NUMBER() OVER (ORDER BY product_code, usage_type) AS service_key,
    product_code,
    usage_type
FROM (SELECT DISTINCT product_code, usage_type FROM cur_line_items);

-- Date dimension — includes derived attributes (weekday, week/month/quarter)
-- so downstream queries can filter/group without doing date math each time
CREATE OR REPLACE TABLE dim_date AS
SELECT
    ROW_NUMBER() OVER (ORDER BY usage_date) AS date_key,
    usage_date,
    DAYNAME(usage_date) AS day_name,
    DAYOFWEEK(usage_date) AS day_of_week,
    CASE WHEN DAYOFWEEK(usage_date) IN (0,6) THEN TRUE ELSE FALSE END AS is_weekend,
    WEEK(usage_date) AS week_number,
    MONTH(usage_date) AS month_number,
    MONTHNAME(usage_date) AS month_name,
    QUARTER(usage_date) AS quarter
FROM (SELECT DISTINCT usage_date FROM cur_line_items);

-- Spot-check each dimension table
SELECT * FROM dim_account;             -- expect 12 rows
SELECT * FROM dim_service;             -- expect ~20 rows (service x usage_type combos)
SELECT * FROM dim_date LIMIT 10;

-- ------------------------------------------------------------
-- Fact table
-- ------------------------------------------------------------

CREATE OR REPLACE TABLE fact_cost AS
SELECT
    c.line_item_id,
    a.account_key,
    s.service_key,
    d.date_key,
    c.region,
    c.operation,
    c.usage_amount,
    c.unblended_cost,
    c.is_injected_anomaly
FROM cur_line_items c
JOIN dim_account a ON c.account_id = a.account_id
JOIN dim_service s ON c.product_code = s.product_code AND c.usage_type = s.usage_type
JOIN dim_date d ON c.usage_date = d.usage_date;

-- ------------------------------------------------------------
-- Integrity validation — row counts and cost totals must match
-- exactly between raw and modeled layers. If they don't, the
-- most common cause is duplicate rows in a dimension table
-- (fans out the join) or NULLs in a join key (drops rows).
-- ------------------------------------------------------------

SELECT COUNT(*) FROM cur_line_items;   -- expect 162,000
SELECT COUNT(*) FROM fact_cost;        -- should match exactly

SELECT SUM(unblended_cost) FROM cur_line_items;
SELECT SUM(unblended_cost) FROM fact_cost;   -- should match exactly
