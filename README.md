# FinOps Cost Intelligence Platform

Cloud cost forecasting, anomaly detection, and executive dashboarding — built on **Snowflake, Python, and Power BI**.

![Architecture](architecture_diagram.png)

## Problem

Cloud teams often lack visibility into where spend is going, why it spikes, and whether current trends will blow the budget. This project simulates a real FinOps (cloud financial operations) workflow: consolidating raw AWS billing data into a governed data model, detecting unusual cost spikes automatically, forecasting future spend, and surfacing it all in an executive-ready dashboard.

## PowerBi
![Executive Summary](summary.png)
![Detialed View](details.png)
## Key Results

| Metric | Result |
|---|---|
| Forecast accuracy (21-day holdout) | **6.64% MAPE** |
| Scale validated at | **8,000,000 rows** (0.77% MAPE at that scale) |
| Cost scenarios (next 12 months, simulated) | Prices rising: **$3.16M**. With a 1-year commitment: **$2.81M** |
| Anomalies detected | **834 flagged**, F1 **0.24** validated against 628 known ground-truth anomalies |
| Data integrity | 100% reconciliation between raw and modeled data, at both scales |

## Cost scenarios for the next 12 months

This part splits cost into **usage × price**, because they change for different reasons. It uses 24 months of simulated billing data that extends this project's usage and price levels, with one 6% server price rise added in March 2026.

![Three cost scenarios](cost_scenarios.png)

| Scenario | Next 12 months | vs. last 12 months |
|---|---|---|
| Prices stay flat | $3.04M | +15.8% |
| Prices rise 6% again in March 2027 | $3.16M | +20.4% |
| Prices rise, with a 1-year commitment on 60% of server cost | $2.81M | +7.1% |

- **Why the bill grew:** 70% of the year-over-year increase came from more usage and 30% from higher prices.
- **Forecast check:** the usage × price forecast was off by 0.6% a month on 6 months it hadn't seen, compared with 4.0% for repeating the last month.
- **Recommendation:** commit 60% of server cost for one year, and leave the rest flexible in case usage falls.

**Limits:** The data and savings are simulated. The 25% discount is an assumption, and the estimate assumes the commitment is fully used. The data grows steadily by design, so the forecast error is lower than a real bill would give.

Code: [`cost_scenarios.ipynb`](cost_scenarios.ipynb). To run it without the original dataset, load [`base_rates.csv`](base_rates.csv) into `base` in place of the first query.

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


## Reproducing the Dataset

The full 162,000-row dataset is generated synthetically rather than committed to the repo (keeps the repo lightweight).
## Tech Stack

`Snowflake` `Python` (pandas, NumPy, statsmodels, scikit-learn) `DuckDB` `SQL` `Power BI` `DAX`

## Notes on Scale

This project was validated at two scales — a primary 162,000-row dataset used for deep analysis, and a second, independently-generated 8,000,000-row dataset (built directly in Snowflake) to confirm the pipeline holds at larger volume. Forecast accuracy improves substantially at the larger scale (6.64% → 0.77% MAPE), which is explained by a statistical variance-reduction effect from aggregating more granular line items per day — not a change in model quality.
