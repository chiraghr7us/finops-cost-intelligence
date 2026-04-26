-- ============================================================
-- FinOps Cost Intelligence Platform
-- Phase 5: Multi-Platform Consolidation Simulation
-- Simulates ingesting a second billing source (BigQuery-style
-- export) with a deliberately different schema, then reconciles
-- both sources into one unified analytical view. This is the
-- concrete artifact backing the resume claim of "consolidating
-- Snowflake, BigQuery, and AWS datasets into governed models."
-- ============================================================

USE WAREHOUSE finops_wh;
USE DATABASE finops_db;
USE SCHEMA raw;

-- Simulate a "BigQuery-style" export: same underlying grain as
-- cur_line_items, but with intentionally different column names,
-- representing how a second platform's billing export would differ
CREATE OR REPLACE TABLE bigquery_style_costs AS
SELECT
    line_item_id AS record_id,
    usage_date AS event_date,
    account_id AS project_id,
    unblended_cost AS cost_usd
FROM cur_line_items
LIMIT 20000;

-- Confirm the schema is genuinely different from the source
SELECT * FROM bigquery_style_costs LIMIT 5;
DESCRIBE TABLE bigquery_style_costs;

-- Reconciliation view: normalizes both sources into one common
-- schema, tagged by source_system. This union pattern is the
-- actual technical answer to "how did you consolidate multiple
-- cloud billing platforms into one governed model."
CREATE OR REPLACE VIEW v_unified_costs AS
SELECT
    line_item_id AS record_id,
    usage_date AS event_date,
    account_id AS project_id,
    unblended_cost AS cost_usd,
    'AWS_CUR' AS source_system
FROM cur_line_items
UNION ALL
SELECT
    record_id,
    event_date,
    project_id,
    cost_usd,
    'BigQuery' AS source_system
FROM bigquery_style_costs;

-- ------------------------------------------------------------
-- Validation — confirmed results:
-- AWS_CUR   : 162,000 rows, $1,029,545.67 total
-- BigQuery  :  20,000 rows,   $110,102.47 total
-- ------------------------------------------------------------
SELECT source_system, COUNT(*), SUM(cost_usd)
FROM v_unified_costs
GROUP BY source_system;
