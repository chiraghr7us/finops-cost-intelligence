# FinOps Cost Intelligence Platform

Cloud cost forecasting, anomaly detection, and executive dashboarding — built on **Snowflake, Python, and Power BI**.

![Architecture](images/architecture_diagram.png)

## Problem

Cloud teams often lack visibility into where spend is going, why it spikes, and whether current trends will blow the budget. This project simulates a real FinOps (cloud financial operations) workflow: consolidating raw AWS billing data into a governed data model, detecting unusual cost spikes automatically, forecasting future spend, and surfacing it all in an executive-ready dashboard.

## Key Results

| Metric | Result |
|---|---|
| Forecast accuracy (21-day holdout) | **6.64% MAPE** |
| Scale validated at | **8,000,000 rows** (0.77% MAPE at that scale) |
| Anomalies detected | **834 flagged**, F1 **0.24** validated against 628 known ground-truth anomalies |
| Data integrity | 100% reconciliation between raw and modeled data, at both scales |

## Architecture

- **Data source:** Synthetic AWS Cost & Usage Report (CUR)-schema data — the same structure real AWS billing exports use. Built and validated at two scales: 162,000 rows (primary) and 8,000,000 rows (scale validation, generated directly in Snowflake).
- **Modeling:** Star schema in Snowflake — one central fact table (`fact_cost`), three conformed dimensions (account, service, date). Validated with exact row-count and cost-total reconciliation at both scales.
- **Analytics:**
  - SQL window functions for 7-day rolling cost trends (`v_rolling_cost`)
  - Python (Holt-Winters exponential smoothing) for forecasting
  - Python z-score based anomaly detection at account+service+day granularity
- **Governance:** A simulated multi-platform consolidation (AWS + BigQuery-style export) reconciled into one unified view via `UNION ALL`, tagged by source system for traceability.
- **Presentation:** A two-page Power BI report — an executive summary (KPIs, trend, service breakdown) and a detail view (anomaly table, forecast-vs-actual chart).

## The Debugging Story

Anomaly detection didn't work on the first attempt — or the second.

The first approach aggregated cost to a daily total and looked for statistical outliers; it flagged **zero anomalies**. The cause: dilution — individual line-item cost spikes were getting averaged away inside much larger daily sums (~900 line items per day).

Moving detection to a finer grain (account + service + day) still failed — the maximum deviation measured was barely above normal variation (max z-score: **2.24**, below the 2.5σ threshold). The cause this time: **masking** — the rolling baseline was accidentally including each day's own value when calculating what "normal" looked like, so a genuine spike was inflating the very number it was being compared against.

Excluding the current value from its own baseline (`.shift(1)` before the rolling calculation) fixed it: max z-score jumped to **17.16**, and the model could finally be validated against 628 known ground-truth anomalies — Precision 0.21, Recall 0.28, F1 0.24, using a fixed, un-tuned threshold to keep the evaluation honest.

Full debugging log with every iteration, root cause, and fix: [`docs/build_guide.md`](docs/build_guide.md)

## Repository Structure

```
finops-cost-intelligence/
├── README.md
├── sql/
│   ├── 01_schema_setup.sql              # Star schema: dim + fact tables, integrity checks
│   ├── 02_rolling_avg_view.sql          # 7-day rolling average window function view
│   ├── 03_anomaly_results_verification.sql
│   └── 04_multi_platform_consolidation.sql   # AWS + BigQuery-style UNION ALL reconciliation
├── notebooks/
│   └── forecasting_and_anomaly_detection.ipynb   # (add your notebook here)
├── data/
│   └── sample/
│       └── finops_cur_sample_preview.csv     # 500-row preview (full 162K dataset generated via script below)
├── images/
│   ├── architecture_diagram.png
│   ├── dashboard_page1_summary.png       # (add your Power BI screenshots here)
│   └── dashboard_page2_detail.png
└── docs/
    └── build_guide.md                    # Full step-by-step build + debugging log
```

## Reproducing the Dataset

The full 162,000-row dataset is generated synthetically rather than committed to the repo (keeps the repo lightweight). See `docs/build_guide.md` Phase 1 for the generator script, or use the 500-row preview in `data/sample/` to inspect the schema directly.

## Tech Stack

`Snowflake` `Python` (pandas, NumPy, statsmodels, scikit-learn) `SQL` `Power BI` `DAX`

## Notes on Scale

This project was validated at two scales — a primary 162,000-row dataset used for deep analysis, and a second, independently-generated 8,000,000-row dataset (built directly in Snowflake) to confirm the pipeline holds at larger volume. Forecast accuracy improves substantially at the larger scale (6.64% → 0.77% MAPE), which is explained by a statistical variance-reduction effect from aggregating more granular line items per day — not a change in model quality. Full explanation in `docs/build_guide.md`, Section 6.
