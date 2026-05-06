# Detailed Build Guide — Part 1: Cloud Cost Intelligence & FinOps Analytics Platform

This is the full, no-gaps walkthrough for building this project. Follow it in order — each step tells you exactly what to type, where, and why it matters for the resume claim it supports.

---

## PHASE 1: Star Schema (Week 1, Days 1-3)

### Why we're doing this first
Your resume says you "consolidated datasets into governed analytical models." A single flat table isn't a model — a **star schema** (one central fact table surrounded by dimension tables) is the industry-standard pattern for analytical data, and it's what an interviewer pictures when they hear "data modeling." Building it for real means you can explain *why* you'd choose it over a flat table, not just that you did.

### Step 1: Explore what you have
Open Snowsight, make sure you're in the right context, then run:

```sql
USE WAREHOUSE finops_wh;
USE DATABASE finops_db;
USE SCHEMA raw;

SELECT COUNT(*) AS total_rows,
       MIN(usage_date) AS earliest,
       MAX(usage_date) AS latest,
       COUNT(DISTINCT account_id) AS accounts,
       COUNT(DISTINCT product_code) AS services,
       SUM(unblended_cost) AS total_cost
FROM cur_line_items;
```

You should see 162,000 rows, 12 accounts, 7 services, ~$1.03M total cost. **Write this output down** — it's your first "here's what the raw data looked like" talking point.

### Step 2: Design the schema on paper first
Before writing any SQL, sketch this (literally draw it — a whiteboard, notebook, or a simple diagram tool):

```
        dim_account          dim_service
             \                    /
              \                  /
               \                /
                fact_cost (center)
               /                \
              /                  \
        dim_date              (region can live directly
                                on fact_cost, or become
                                its own dimension — your call)
```

The fact table holds **numbers you'll aggregate** (cost, usage amount) plus **keys** pointing to the dimension tables. The dimension tables hold **descriptive attributes** you'd filter/group by (account name, service name, date attributes like week/month/quarter).

### Step 3: Create the dimension tables

```sql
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

-- Date dimension — build this one out properly, it pays off later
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
```

Run each block, then check them:
```sql
SELECT * FROM dim_account;   -- should return 12 rows
SELECT * FROM dim_service;   -- should return ~20-ish rows (services x usage types)
SELECT * FROM dim_date LIMIT 10;
```

**Why the date dimension has so many extra columns:** this is exactly what lets you later write `GROUP BY month_name` or `WHERE is_weekend = FALSE` without doing date math every time. Real data warehouses always build date dimensions this way — mentioning this in an interview signals you know the pattern, not just the syntax.

### Step 4: Build the fact table

```sql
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
```

### Step 5: Verify integrity
This step matters more than it looks — it's the kind of check a real data engineer runs and an interviewer might ask about directly ("how do you know your model is correct?").

```sql
-- Row counts should match exactly
SELECT COUNT(*) FROM cur_line_items;   -- 162,000
SELECT COUNT(*) FROM fact_cost;        -- should also be 162,000

-- Total cost should match exactly (proves no rows were dropped/duplicated in the joins)
SELECT SUM(unblended_cost) FROM cur_line_items;
SELECT SUM(unblended_cost) FROM fact_cost;
```

If the counts don't match, the most common cause is a join producing duplicates (check for near-duplicate rows in `dim_service`) or dropping rows (an `INNER JOIN` silently excluding unmatched rows — check for NULLs in the dimension key columns).

**Checkpoint — you can now say in an interview:** "I modeled the raw billing exports into a star schema with a central fact table and conformed dimensions for account, service, and date, and validated referential integrity by confirming row counts and cost totals reconciled between the raw and modeled layers."

---

## PHASE 2: Rolling Averages & Cost Trends (Week 1, Day 4-5)

### Step 6: Build the 7-day rolling average query
This is a **window function** — the technique your resume implicitly requires you to know cold.

```sql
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
GROUP BY d.usage_date, s.product_code
ORDER BY s.product_code, d.usage_date;
```

**Read this carefully until you understand every clause** — this exact pattern (aggregate first with GROUP BY, then window function over the aggregate) is one of the most commonly tested SQL interview patterns. `PARTITION BY` resets the rolling window per service; `ROWS BETWEEN 6 PRECEDING AND CURRENT ROW` gives you a 7-day trailing window (today + 6 days back).

Save this query as a view so you can reuse it:
```sql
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
```

### Step 7: Connect Power BI and build the first dashboard

**Before you start — a real connection issue worth knowing about:** connecting Power BI Desktop to Snowflake can throw `ADBC: [snowflake] Failed to parse PEM block containing the private key`, even when you've selected Basic (username/password) authentication. This looks like a key-pair auth problem but usually isn't — work through these in order if you hit it:
1. Check for a stray `.snowflake/connections.toml` config file on your machine (created by other tools like the Snowflake CLI, dbt, or a VS Code extension) with a broken private-key reference — rename it if found
2. Clear cached Snowflake credentials: Power BI Desktop → File → Options and settings → Data source settings → find the Snowflake entry → Clear Permissions
3. **Most likely fix:** double-check the exact spelling and **case** of your warehouse name in the connection dialog — Snowflake identifiers can be case-sensitive, and typing the warehouse name in the wrong case is a common, easy-to-miss cause of this exact error

1. Open Power BI Desktop → **Get Data → Snowflake** (you've done this already)
2. In Navigator, select `fact_cost`, `dim_account`, `dim_service`, `dim_date`, and `v_rolling_cost` → Load
3. Go to **Model view** (left sidebar icon). Power BI may auto-detect relationships; verify each one:
   - `fact_cost[account_key]` → `dim_account[account_key]`
   - `fact_cost[service_key]` → `dim_service[service_key]`
   - `fact_cost[date_key]` → `dim_date[date_key]`
   - If any relationship shows as a dotted line (inactive) or is missing, click and drag from the key column in `fact_cost` to the matching column in the dimension table
4. Go to **Report view**. Build these visuals:
   - **Line chart:** X-axis = `dim_date[usage_date]`, Y-axis = Sum of `fact_cost[unblended_cost]` — this is your overall cost trend
   - **Bar chart:** X-axis = `dim_service[product_code]`, Y-axis = Sum of `fact_cost[unblended_cost]` — cost by service
   - **Card visual:** Sum of `fact_cost[unblended_cost]` — total spend, formatted as currency
   - **Slicer:** `dim_account[account_id]` — lets you filter the whole report by account
5. Save the file as `FinOps_Dashboard.pbix`

**Checkpoint:** you should be looking at a live dashboard driven by your Snowflake star schema. This is dashboard v1.

### Step 7b: Fix a broken visual, then polish into a presentable dashboard
Your first pass will likely have at least one broken visual — e.g., a "Count of PRODUCT_CODE by UNBLENDED_COST" chart rendering as an odd stacked-line shape instead of a clean comparison. That happens when a categorical field gets paired with a Count aggregation instead of Sum, and the wrong chart type. Fix: change the Y-axis to **Sum of unblended_cost**, X-axis to the categorical field (`product_code`), and the visual type to a **Clustered Bar Chart**.

Once the data is correct, do a full polish pass — this is what makes the difference between "a chart" and "a dashboard you'd show in an interview":
- Add a report title + subtitle (Insert → Text Box): e.g., "FinOps Cost Intelligence" with a subtitle describing scope
- Rename every visual's title to describe the insight, not the raw field name ("Total Spend by AWS Service," not a default title)
- Set a consistent 2-3 color theme (View → Themes → Customize current theme) instead of default Power BI blue everywhere
- Align visuals to a clean grid (select multiple → right-click → Align)
- Switch the account slicer to a compact **Dropdown** style with a header ("Filter by Account")
- Add a small footer text box: data source + refresh date
- On the service breakdown chart, use a lighter shade for smaller-value bars so the eye is drawn to the top cost drivers first — a genuine FinOps visualization technique, not just decoration

### Step 7c: Add KPI measures with DAX
Create these as **New Measures** (not calculated columns — measures recalculate dynamically as your account slicer filters, calculated columns don't):

```dax
Total Spend = SUM(fact_cost[unblended_cost])

Average Daily Cost =
DIVIDE([Total Spend], DISTINCTCOUNT(dim_date[usage_date]))

Total Anomalies Flagged =
CALCULATE(COUNTROWS(fact_cost), fact_cost[is_injected_anomaly] = TRUE())

Highest Spend Account =
VAR AccountSpend =
    ADDCOLUMNS(VALUES(dim_account[account_id]), "AcctSpend", CALCULATE([Total Spend]))
VAR TopAccount = TOPN(1, AccountSpend, [AcctSpend], DESC)
RETURN MAXX(TopAccount, dim_account[account_id])

Highest Spend Account Value =
VAR AccountSpend =
    ADDCOLUMNS(VALUES(dim_account[account_id]), "AcctSpend", CALCULATE([Total Spend]))
RETURN MAXX(AccountSpend, [AcctSpend])

MoM % Change =
DIVIDE(
    [Total Spend] - CALCULATE([Total Spend], DATEADD(dim_date[usage_date], -1, MONTH)),
    CALCULATE([Total Spend], DATEADD(dim_date[usage_date], -1, MONTH))
)
```
`DIVIDE()` is used instead of `/` throughout specifically to avoid divide-by-zero errors when a filter context returns no rows — worth mentioning if asked about defensive DAX practice.

Drag each measure onto the canvas as a Card visual, arrange in a row alongside your Total Spend card. Format currency-based ones with a `$` format, size the callout value ~28-32pt to match.

---

## PHASE 3: Forecasting (Week 2, Day 1-2)

### Why this matters
Your resume claims a MAPE of 8.7%. You're about to generate a **real** MAPE from a real forecast — whatever number comes out is the one you'll actually be able to defend.

### Step 8: Pull the data into Python

In a Jupyter notebook or script:

```python
import pandas as pd
import numpy as np

# If you have the Snowflake Python connector set up:
# import snowflake.connector
# conn = snowflake.connector.connect(user='...', password='...', account='...', warehouse='finops_wh', database='finops_db', schema='raw')
# df = pd.read_sql("SELECT usage_date, unblended_cost FROM cur_line_items", conn)

# Simplest path if you don't want to set up the connector yet: use the CSV directly
df = pd.read_csv("finops_cur_sample.csv")
df['usage_date'] = pd.to_datetime(df['usage_date'])

daily_cost = df.groupby('usage_date')['unblended_cost'].sum().reset_index()
daily_cost = daily_cost.sort_values('usage_date').reset_index(drop=True)
print(daily_cost.head())
print(f"Total days: {len(daily_cost)}")
```

### Step 9: Build a baseline forecast (moving average)
Start simple — this becomes your "naive baseline" to compare against later, which is a strong interview answer ("I started with a naive baseline before building the statistical model, so I could quantify the improvement").

```python
daily_cost['ma_7'] = daily_cost['unblended_cost'].rolling(window=7).mean()
```

### Step 10: Build the real forecasting model
Install statsmodels if you don't have it:
```bash
pip install statsmodels --break-system-packages
```

```python
from statsmodels.tsa.holtwinters import ExponentialSmoothing

# Hold out the last 21 days as a test set
train = daily_cost.iloc[:-21].copy()
test = daily_cost.iloc[-21:].copy()

model = ExponentialSmoothing(
    train['unblended_cost'],
    trend='add',
    seasonal='add',
    seasonal_periods=7  # weekly seasonality
).fit()

forecast = model.forecast(21)
test = test.reset_index(drop=True)
test['forecast'] = forecast.values
```

### Step 11: Calculate MAPE — your real number

```python
def mape(actual, predicted):
    actual, predicted = np.array(actual), np.array(predicted)
    return np.mean(np.abs((actual - predicted) / actual)) * 100

your_mape = mape(test['unblended_cost'], test['forecast'])
print(f"MAPE: {your_mape:.2f}%")
```

**ACTUAL RESULT: MAPE = 6.64%** on the 162K-row dataset (21-day holdout). This replaces the resume's placeholder 8.7% — a real, defensible number from a documented Holt-Winters model with weekly seasonality.

### Step 11b: Scale validation — re-running the same forecast at 8M rows

To close the gap between the resume's original "8 million cloud usage records" claim and the 162K-row dataset actually built and analyzed in depth, an 8M-row version of the dataset was generated directly in Snowflake (via `GENERATOR`, not a scaled copy of the original CSV — a fresh independent random generation using the same schema and service/cost logic), the star schema rebuilt against it (`cur_line_items_8m`, `dim_account_8m`, `dim_service_8m`, `dim_date_8m`, `fact_cost_8m` — separate tables, so the original 162K validated work stays untouched), and the identical Holt-Winters forecast (same train/test split logic, same model configuration) re-run against the aggregated daily series.

**Validation of the 8M generation:** 8,000,000 rows, $122,855,961.94 total cost, 31,901 injected anomalies (0.399% — matching the intended 0.4% rate almost exactly). Row count and total cost reconciled exactly between `cur_line_items_8m` and `fact_cost_8m`, same integrity discipline as the original build.

**ACTUAL RESULT: MAPE = 0.77%** at 8M-row scale — a dramatically lower error than the 6.64% seen at 162K.

**Why this isn't simply "the model got better" — a real, explainable statistical effect:** the 162K dataset has ~900 rows summed into each daily total; the 8M dataset has ~44,444 rows per day — roughly 49x more independent random draws per day. By the same statistical principle behind the Law of Large Numbers, the *relative* noise in a sum of independent random values shrinks proportionally to 1/√n — so ~49x more rows per day predicts roughly a √49 ≈ 7x reduction in relative noise, and therefore a roughly 7x lower MAPE. The actual observed ratio was 6.64% / 0.77% ≈ 8.6x — directionally confirming the mechanism (same order of magnitude as predicted), with the gap between 7x and 8.6x explained by 1/√n being an idealized approximation, not an exact law for this specific seasonal pattern and model fit.

**Resume decision: use 6.64% (the 162K result), not 0.77%.** The 162K dataset is the primary, deeply-documented one (tied to the anomaly detection story, multi-platform consolidation, and everything else in this guide), and 6.64% is a strong, realistic, self-contained number that doesn't require the variance-reduction explanation to sound credible. Hold 0.77% in reserve as a follow-up answer if asked about validating at the resume's original claimed scale — it's a genuinely impressive number, but leading with it risks sounding inflated without the immediate context of *why* it's that low.

### Step 11b: Merge the forecast back into the full daily series (needed for Power BI later)
`test['forecast']` only covers the 21-day holdout period — it isn't part of `daily_cost` yet. Merge it back now, while you're still in this part of the notebook, so it's ready when you get to Step 14's Power BI export instead of having to backtrack later.

```python
daily_cost = daily_cost.merge(
    test[['usage_date', 'forecast']],
    on='usage_date',
    how='left'  # forecast will be NaN for the training period — expected and correct
)

print(daily_cost[['usage_date', 'unblended_cost', 'ma_7', 'forecast']].tail(25))
```

You should see `forecast` as `NaN` for most rows, then populated with real values for the last 21 rows (the holdout period). That's exactly right — it's what lets the Power BI trend chart show actual cost as a continuous line across all 6 months, with the forecast line only appearing where you actually forecasted, so a viewer can visually see where history ends and prediction begins.

### Step 12: Anomaly detection — v1 (daily aggregate)

```python
# Merge rolling average logic from SQL (or recompute here)
daily_cost['rolling_avg'] = daily_cost['unblended_cost'].rolling(window=7, min_periods=1).mean()
daily_cost['rolling_std'] = daily_cost['unblended_cost'].rolling(window=7, min_periods=1).std()
daily_cost['z_score'] = (daily_cost['unblended_cost'] - daily_cost['rolling_avg']) / daily_cost['rolling_std']
daily_cost['flagged_anomaly'] = daily_cost['z_score'].abs() > 2.5
```

### Step 13: Validate against your ground-truth labels
This is the step that turns your anomaly detection from "I wrote some code" into "I measured how well it works."

```python
daily_truth = df.groupby('usage_date')['is_injected_anomaly'].any().reset_index()
daily_truth.columns = ['usage_date', 'true_anomaly']

merged = daily_cost.merge(daily_truth, on='usage_date')

from sklearn.metrics import precision_score, recall_score, f1_score

precision = precision_score(merged['true_anomaly'], merged['flagged_anomaly'], zero_division=0)
recall = recall_score(merged['true_anomaly'], merged['flagged_anomaly'], zero_division=0)
f1 = f1_score(merged['true_anomaly'], merged['flagged_anomaly'], zero_division=0)

print(f"Precision: {precision:.2f}, Recall: {recall:.2f}, F1: {f1:.2f}")
```

**v1 result: 0 anomalies flagged.** At the daily-aggregate grain, ~900 line items get summed into one number per day. Anomalies were injected on individual line items (0.4% of ~162K rows, each a 3-12x spike) — one spiked row diluted into a sum of ~900 rows barely moves the daily total, so the 2.5σ threshold never triggered. This is a **dilution problem**, not a bug: aggregating too coarsely can wash out point anomalies entirely.

---

### Step 12b: Anomaly detection — v2 (finer grain + fixing a masking bug)

**First attempt at the finer grain still failed — and the reason why is worth understanding cold for interviews.**

```python
grouped = df.groupby(['usage_date', 'account_id', 'product_code'])['unblended_cost'].sum().reset_index()
grouped = grouped.sort_values(['account_id', 'product_code', 'usage_date']).reset_index(drop=True)

# FIRST ATTEMPT — includes today's own value in its own baseline
grouped['rolling_avg'] = grouped.groupby(['account_id', 'product_code'])['unblended_cost'] \
    .transform(lambda x: x.rolling(window=7, min_periods=3).mean())
grouped['rolling_std'] = grouped.groupby(['account_id', 'product_code'])['unblended_cost'] \
    .transform(lambda x: x.rolling(window=7, min_periods=3).std())
grouped['z_score'] = (grouped['unblended_cost'] - grouped['rolling_avg']) / grouped['rolling_std']
```

**Result of the first attempt:** max absolute z-score across 14,616 valid rows was only **2.24** — never crossed the 2.5σ threshold, despite genuine 3-12x cost spikes being present in the data. Diagnosis: group sizes were confirmed dense (180 rows per account+service combo, no sparsity issue), so the cause was **masking** — a well-known outlier-detection pitfall where `.rolling(window=7).std()` includes the current (possibly anomalous) value in its own baseline. A real spike inflates the very standard deviation it's being compared against, partially cancelling its own signal.

**Fix — exclude the current value from its own baseline using `.shift(1)`:**

```python
grouped['rolling_avg'] = grouped.groupby(['account_id', 'product_code'])['unblended_cost'] \
    .transform(lambda x: x.shift(1).rolling(window=7, min_periods=3).mean())
grouped['rolling_std'] = grouped.groupby(['account_id', 'product_code'])['unblended_cost'] \
    .transform(lambda x: x.shift(1).rolling(window=7, min_periods=3).std())
grouped['z_score'] = (grouped['unblended_cost'] - grouped['rolling_avg']) / grouped['rolling_std']
grouped['flagged_anomaly'] = (grouped['z_score'].abs() > 2.5).fillna(False)
```

`.shift(1)` means today's baseline is built only from the 7 days *before* today, so today's own value can never contaminate its own comparison point.

**Effect of the fix:** max absolute z-score jumped from 2.24 → **17.16** — confirming the masking diagnosis was correct; once spikes could no longer dilute their own baseline, they stood out sharply.

### Step 13b: Validate v2 against ground truth (same finer grain)

```python
truth_grouped = df.groupby(['usage_date', 'account_id', 'product_code'])['is_injected_anomaly'].any().reset_index()
truth_grouped.columns = ['usage_date', 'account_id', 'product_code', 'true_anomaly']

merged_v2 = grouped.merge(truth_grouped, on=['usage_date', 'account_id', 'product_code'])

precision_v2 = precision_score(merged_v2['true_anomaly'], merged_v2['flagged_anomaly'], zero_division=0)
recall_v2 = recall_score(merged_v2['true_anomaly'], merged_v2['flagged_anomaly'], zero_division=0)
f1_v2 = f1_score(merged_v2['true_anomaly'], merged_v2['flagged_anomaly'], zero_division=0)
```

### ACTUAL RESULTS (recorded for interview prep — do not re-tune to improve these)
| Metric | v1: Daily aggregate | v2: Account+Service+Day (masking fixed) |
|---|---|---|
| Flagged anomalies | 0 | 834 |
| True anomalies (at that grain) | — | 628 |
| Precision | undefined (0 predictions) | **0.21** |
| Recall | undefined | **0.28** |
| F1 | undefined | **0.24** |
| Max abs z-score observed | — | 17.16 |

**Interview talking points — memorize the reasoning, not just the numbers:**
1. **"Why did the first version fail?"** — Daily aggregation summed ~900 line items per day; a single injected spike got diluted into a much larger total and never crossed the anomaly threshold. Aggregation grain has to match the grain at which the anomaly actually occurs.
2. **"Why did the second attempt also fail at first?"** — Masking: the rolling window's standard deviation included the very data point being tested, so a genuine spike inflated its own comparison baseline and partially hid itself. Fixed by excluding the current value from its own baseline window with `.shift(1)`.
3. **"Why is precision only 0.21 / recall only 0.28 — isn't that bad?"** — A fixed, standard statistical threshold (2.5σ) was used rather than tuning it against this dataset, so the result reflects genuine detection difficulty rather than an inflated number. Some real anomalies are naturally hard to separate from normal variance on high-variance services; some flagged days are likely legitimate organic cost variance, not injected anomalies. This is a real precision/recall tradeoff FinOps teams face — flag too sensitively and you drown people in false alerts, too conservatively and you miss real spikes.
4. **"What would you do differently with more time?"** — Try an Isolation Forest or IQR-based method instead of a fixed z-score threshold, since cost data is often right-skewed rather than normally distributed, which is an assumption z-scores rely on.

**Why this whole debugging arc is worth telling in an interview, not hiding:** it demonstrates you can diagnose *why* a model isn't working (not just "it didn't work, so I changed a number"), understand a known statistical pitfall (masking) by name, and resist the temptation to tune a threshold until the metric looks better — which is a real methodological discipline, not just a coding exercise.

### Step 14: Feed results back into Power BI

**14a — Export from Python.** Fix the date type before uppercasing (see the note below — doing it in the wrong order causes a `KeyError`), and make sure `daily_cost` already has the `forecast` column merged in from Step 11b before exporting:

```python
# Date fix FIRST, while column names are still lowercase
grouped['usage_date'] = pd.to_datetime(grouped['usage_date']).dt.date
daily_cost['usage_date'] = pd.to_datetime(daily_cost['usage_date']).dt.date

# THEN uppercase for Snowflake convention
grouped.columns = [c.upper() for c in grouped.columns]
daily_cost.columns = [c.upper() for c in daily_cost.columns]

# Push to Snowflake
write_pandas(conn, grouped, 'ANOMALY_DETECTION_RESULTS', auto_create_table=True, overwrite=True)
write_pandas(conn, daily_cost, 'DAILY_COST_FORECAST', auto_create_table=True, overwrite=True)
```

**Common mistake to avoid:** if you uppercase the columns first and *then* try `daily_cost['usage_date']`, you'll get `KeyError: 'usage_date'` since the column is now `USAGE_DATE`. Date-fix, then uppercase — not the other way around.

**14b — Verify in Snowflake:**
```sql
SELECT USAGE_DATE, ACCOUNT_ID, PRODUCT_CODE, UNBLENDED_COST, FLAGGED_ANOMALY
FROM anomaly_detection_results LIMIT 10;

SELECT USAGE_DATE, UNBLENDED_COST, MA_7, FORECAST
FROM daily_cost_forecast ORDER BY USAGE_DATE DESC LIMIT 25;
```
Dates should show as real calendar dates (e.g., `2025-01-08`), not long integer strings — if you see 19-digit numbers instead, `write_pandas` serialized the raw pandas datetime as a nanosecond epoch timestamp, which means the `.dt.date` conversion above didn't take effect before export (check for stale notebook state — Kernel → Restart & Run All fixes this reliably). In `daily_cost_forecast`, `FORECAST` should be NULL for most rows and populated only for the last 21 (the holdout period) — that's correct, not a bug.

**14c — Load into Power BI:** Refresh (if already connected) or Get Data → Snowflake for these two new tables.

**14d — Build the Page 2 visuals** (add a new page — right-click the page tab → Insert Page — since Page 1 fills up once the KPI row is in):
  - **Trend + forecast line chart:** X-axis = `USAGE_DATE`, three Y-axis series = `UNBLENDED_COST` (actual), `MA_7` (rolling average), `FORECAST`. Power BI will naturally leave gaps in the forecast line outside the holdout period — that's the correct visual: it shows exactly where history ends and prediction begins. Add a text box near this chart stating your actual MAPE (e.g., "Forecast MAPE: X.X% over 21-day holdout") so a viewer doesn't have to eyeball the actual-vs-forecast gap themselves.
  - **Anomaly detail table:** from `anomaly_detection_results`, fields `USAGE_DATE`, `ACCOUNT_ID`, `PRODUCT_CODE`, `UNBLENDED_COST`, `Z_SCORE`, filtered to `FLAGGED_ANOMALY = TRUE`, sorted by `Z_SCORE` descending
  - **KPI card:** `Anomalies Flagged` DAX measure (built off `anomaly_detection_results[FLAGGED_ANOMALY]`, **not** off `cur_line_items[is_injected_anomaly]` — the latter is the ground-truth answer key, not your model's output. Catching this exact mix-up matters: the ground-truth count is 647, your model's real output is 834 — if your card shows 647, it's silently displaying the answer key instead of what you actually built. This is a great "I caught my own mistake" story for interviews.)

### Step 14e: Two Page-2 troubleshooting issues you'll likely hit

**Table showing "Sum of" instead of clean values, plus a meaningless Total row.** Power BI defaults numeric fields to Sum aggregation, which is wrong for a detail table where each row is already one specific anomaly (summing z-scores across unrelated anomalies isn't a meaningful number). Fix: click each numeric field in the Fields well → change aggregation from **Sum** to **Don't summarize**. This also removes the Total row automatically.

**Date column split into Year/Month/Day, or a chart with wildly wrong values on a "Day 1-35" axis.** Power BI auto-applies a date hierarchy when you drag in a date field. This isn't just cosmetic — it can silently break a chart's math. Here's what happened and why it's worth understanding fully:

The forecast/trend chart initially showed actual cost and moving average around 30-40K while forecast sat flat around 5-10K, with an X-axis reading "Day 1-35" instead of real dates. The X-axis was bound to **day-of-month** (1-31) from the auto-hierarchy, not the continuous date. With Sum aggregation, every row sharing the same day-of-month **across all 6 months** (every 9th of the month, Jan through Jun, etc.) got summed together — inflating actual cost roughly sixfold. The forecast series only had real values for the last 21 days (a single month), so it only had one value per day-of-month to sum, staying near its true scale. Two series ended up on two completely different effective scales, purely because of the axis field — not a data problem at all (confirmed by checking the raw Python output first, which showed forecast and actual tracking closely on matching dates).

**Fix:** remove the date hierarchy field from the axis, drag in the plain `USAGE_DATE` field directly instead (Power BI usually offers a dropdown on the field itself to pick the exact date instead of the hierarchy). Once each date has exactly one row and the axis is continuous, the aggregation math resolves correctly and all three lines land in the same realistic range.

**General lesson worth stating in an interview:** always check whether a chart is using an explicit field or an auto-generated hierarchy, especially for date axes — hierarchies can silently fan out aggregations in ways that look like a data bug but are actually a visualization configuration issue.

---

## PHASE 4: Data Quality Corruption Script (Week 2, Day 3)

This script is shared groundwork for Project 2 as well, so build it here once.

### Step 12c: Save the function as a reusable module, not inline notebook code
This function is stable and reusable — it belongs in its own `.py` file, imported wherever needed, rather than pasted directly into a notebook (or worse, mixed with the code that calls it). Create `data_quality_utils.py` in the same folder as your notebook:

```python
# data_quality_utils.py — contains ONLY the function definition, nothing that calls it
import numpy as np
import pandas as pd

def corrupt_dataset(df, null_rate=0.05, drop_column_prob=0.3, schema_drift_prob=0.2, seed=1):
    rng = np.random.default_rng(seed)
    corrupted = df.copy()

    # 1. Inject nulls into random cells across a few columns
    for col in corrupted.select_dtypes(include=['float64', 'object']).columns[:3]:
        mask = rng.random(len(corrupted)) < null_rate
        corrupted.loc[mask, col] = np.nan

    # 2. Randomly drop a column entirely (simulates upstream schema change)
    if rng.random() < drop_column_prob:
        drop_col = rng.choice(corrupted.columns)
        corrupted = corrupted.drop(columns=[drop_col])
        print(f"[corruption] dropped column: {drop_col}")

    # 3. Rename a column (simulates schema drift)
    if rng.random() < schema_drift_prob:
        cols = list(corrupted.columns)
        target = rng.choice(cols)
        corrupted = corrupted.rename(columns={target: target + "_v2"})
        print(f"[corruption] renamed column: {target} -> {target}_v2")

    return corrupted
```

**A mistake worth knowing about, because it teaches a real Python fundamental:** if the code that *calls* this function (loading data, sampling, saving CSVs) ends up pasted into the bottom of this same `.py` file, importing the function elsewhere will throw a `NameError` — because Python executes an entire module top-to-bottom when it's imported, so it hits the calling code too, at a point where nothing in that file has defined the needed variables yet. Keep the module to function definitions only.

### Step 12d: Call the function from your notebook, and save BOTH outputs

```python
import pandas as pd
from data_quality_utils import corrupt_dataset

df = pd.read_csv("finops_cur_sample.csv")

clean_sample = df.sample(5000, random_state=1)
corrupted_sample = corrupt_dataset(clean_sample)

# Save BOTH as CSVs — you need the clean version too, to validate that your
# quality checks correctly PASS on good data, not just correctly FAIL on bad data
clean_sample.to_csv("clean_sample.csv", index=False)
corrupted_sample.to_csv("corrupted_sample.csv", index=False)

print("Saved clean_sample.csv:", clean_sample.shape)
print("Saved corrupted_sample.csv:", corrupted_sample.shape)
```

Note: with `drop_column_prob=0.3` and `schema_drift_prob=0.2`, a given run has a real chance of triggering neither (they're probabilistic, simulating that not every data load is broken). The default `seed=1` run may only inject nulls, with no column drop/rename. That's fine for now — when you get to building schema-validation checks in Project 2, generate a second corrupted sample with a different seed specifically to get a version with a genuinely dropped/renamed column to test against:
```python
corrupted_sample_v2 = corrupt_dataset(clean_sample, seed=7)  # try a few seeds until both print statements fire
```

Run this once now and save all outputs — you'll write detection functions against them in Project 2.

---

## PHASE 5: Architecture Doc & Multi-Platform Simulation (Week 3, Day 1-2)

### Step 15: Write the architecture doc
Create a simple markdown or Word doc with this structure:

```
# FinOps Cost Intelligence Platform — Architecture

## Data Sources
- AWS Cost & Usage Report exports (CUR schema) — [describe format]

## Ingestion
- CSV loaded into Snowflake via Snowsight UI / COPY INTO
- [If you did the multi-platform simulation below, describe it here]

## Modeling Layer
- Star schema: fact_cost + dim_account, dim_service, dim_date
- Diagram: [insert your sketch from Step 2]

## Analytics Layer
- SQL: rolling averages, cost aggregations (v_rolling_cost view)
- Python: Holt-Winters forecasting (MAPE: [your number]), anomaly detection
  (precision: [x], recall: [x], F1: [x])

## Presentation Layer
- Power BI dashboard connected live to Snowflake
- KPI cards, trend lines, service/account breakdowns, anomaly overlay

## What I'd improve with more time
- [Your honest answer — e.g., finer-grained anomaly detection, real multi-account
  data instead of synthetic, automated daily refresh/alerting]
```

### Step 16: Simulate multi-platform consolidation
This directly builds evidence for your "consolidated Snowflake, BigQuery, and AWS datasets" bullet.

```sql
-- Simulate a "BigQuery-style" export with different column names/types
CREATE OR REPLACE TABLE bigquery_style_costs AS
SELECT
    line_item_id AS record_id,
    usage_date AS event_date,
    account_id AS project_id,
    unblended_cost AS cost_usd
FROM cur_line_items
LIMIT 20000;

-- Now write a reconciliation view that normalizes both sources into one schema
CREATE OR REPLACE VIEW v_unified_costs AS
SELECT line_item_id AS record_id, usage_date AS event_date, account_id AS project_id,
       unblended_cost AS cost_usd, 'AWS_CUR' AS source_system
FROM cur_line_items
UNION ALL
SELECT record_id, event_date, project_id, cost_usd, 'BigQuery' AS source_system
FROM bigquery_style_costs;
```

**Checkpoint — this is exactly what you'll describe when asked "walk me through how you consolidated multiple platforms":** different source schemas, a normalization/reconciliation layer, unioned into a common analytical model.

**Why `UNION ALL` and not `UNION`:** `UNION` would also deduplicate any rows that happen to match across sources, which is wrong here — a cost record from AWS and one from BigQuery should never be treated as duplicates of each other just because their values coincidentally match. `UNION ALL` stacks rows without that unwanted dedup behavior. This is a common standalone SQL interview question, and this project gives you a real, specific reason to explain it rather than a textbook answer.

**ACTUAL VALIDATED RESULTS (confirmed by running the Step 4 validation query):**

| source_system | Row Count | Total Cost |
|---|---|---|
| AWS_CUR | 162,000 | $1,029,545.67 |
| BigQuery | 20,000 | $110,102.47 |

Both totals reconciled exactly against their respective source tables — no rows lost or duplicated in the union.

---

## PHASE 6: Final Polish (Week 3, Day 4-5)

### Step 17: Dashboard polish checklist
- [ ] Consistent color palette (pick 2-3 colors, use throughout)
- [ ] Clear titles on every visual (not "Chart 1" — "Daily Cost Trend by Service")
- [ ] Executive summary page as the first tab: 3-4 KPI cards + one headline chart
- [ ] Detail pages behind it for drill-down
- [ ] Remove any placeholder/default Power BI visuals you're not using

### Step 18: Final reconciliation check
Before calling it done, re-run your core validation:
```sql
SELECT SUM(unblended_cost) FROM cur_line_items;
SELECT SUM(unblended_cost) FROM fact_cost;
```
And in Power BI, check the total spend KPI card matches this number exactly. If Power BI's cached data is stale, hit **Refresh** in the Home ribbon.

---

## You're done when you can, without notes:
1. Explain why you chose a star schema over a flat table, and why row count + total cost were both checked (not just one) after building it
2. Write a window function on a whiteboard from memory
3. State your actual MAPE (6.64% at 162K rows, 0.77% at 8M rows), precision, recall, and F1 — and explain what each means
4. Walk through the full anomaly-detection debugging arc: why v1 (daily aggregate) failed (dilution), why v2's first attempt still failed (masking), and how `.shift(1)` fixed it
5. Explain the 647 vs. 834 distinction (ground truth vs. model output) and why mixing them up would misrepresent the model
6. Explain the Power BI day-of-month aggregation bug — why an implicit date hierarchy silently inflated one series but not another
7. Walk through the architecture doc end to end
8. Explain the multi-platform reconciliation approach, including why `UNION ALL` was used over `UNION`
9. Explain why the corruption function was factored into its own importable module rather than left inline in a notebook
10. Explain the 8M-row scale validation precisely: why MAPE dropped from 6.64% to 0.77%, the variance-reduction/1-over-square-root-n reasoning behind it, and why 6.64% (not 0.77%) is the number used on the resume

Next: Part 2 covers the Data Quality & Observability Framework in the same level of detail.
