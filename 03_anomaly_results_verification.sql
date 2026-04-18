-- ============================================================
-- FinOps Cost Intelligence Platform
-- Phase 3: Anomaly Detection Results — Verification
-- anomaly_detection_results is populated from Python (write_pandas)
-- after the account+service+day, masking-corrected z-score
-- detection (see project guide Phase 3, Steps 12b-13b for the
-- full detection logic and precision/recall/F1 results).
-- These queries just confirm the upload landed correctly.
-- ============================================================

USE WAREHOUSE finops_wh;
USE DATABASE finops_db;
USE SCHEMA raw;

-- Confirm anomaly count matches what Python reported (expect 834 flagged)
SELECT COUNT(*), SUM(CASE WHEN FLAGGED_ANOMALY THEN 1 ELSE 0 END) AS anomaly_count
FROM anomaly_detection_results;

-- Spot-check flagged anomalies, ordered to see the most extreme first
SELECT * FROM anomaly_detection_results
WHERE FLAGGED_ANOMALY = TRUE
ORDER BY Z_SCORE DESC
LIMIT 20;

-- Confirm dates loaded correctly as DATE type, not nanosecond epoch
-- integers (see project guide: write_pandas serialization issue)
SELECT USAGE_DATE, ACCOUNT_ID, PRODUCT_CODE, UNBLENDED_COST, FLAGGED_ANOMALY
FROM anomaly_detection_results
LIMIT 10;

SELECT MIN(USAGE_DATE), MAX(USAGE_DATE) FROM anomaly_detection_results;

-- Same check for the forecast table
SELECT USAGE_DATE, UNBLENDED_COST, MA_7, FORECAST
FROM daily_cost_forecast
ORDER BY USAGE_DATE DESC
LIMIT 25;
