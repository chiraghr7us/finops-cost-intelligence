-- ============================================================
-- FinOps Cost Intelligence Platform
-- Phase 2: Rolling Cost Trend View
-- 7-day trailing rolling average per service, built on top of
-- the star schema. Used as a baseline reference for the Python
-- anomaly detection work (Phase 3) and as a Power BI data source.
-- ============================================================

USE WAREHOUSE finops_wh;
USE DATABASE finops_db;
USE SCHEMA raw;

-- Saved as a view so it can be queried directly from Power BI
-- and reused without re-writing the window function each time.
CREATE OR REPLACE VIEW v_rolling_cost AS
SELECT
    d.usage_date,
    s.product_code,
    SUM(f.unblended_cost) AS daily_cost,
    AVG(SUM(f.unblended_cost)) OVER (
        PARTITION BY s.product_code
        ORDER BY d.usage_date
        ROWS BETWEEN 6 PRECEDING AND CURRENT ROW
    ) AS rolling_7day_avg
FROM fact_cost f
JOIN dim_date d ON f.date_key = d.date_key
JOIN dim_service s ON f.service_key = s.service_key
GROUP BY d.usage_date, s.product_code;

-- Note: GROUP BY runs first to get one row per (date, service),
-- then the window function computes the rolling average over
-- those aggregated rows. PARTITION BY resets the window per
-- service so trends aren't blended across unrelated services.

SELECT * FROM v_rolling_cost ORDER BY product_code, usage_date LIMIT 20;
