# CR8806 — Three dashboard surfaces, one Google Sheets source

## Architecture

Router CR8806 → existing Apps Script `doPost` → same bound Google Sheets workbook.

- **Web App**: existing `Code.gs` + `Dashboard.html`, unchanged. Update the *existing* Apps Script deployment when editing these files to retain its `/exec` URL.
- **Sheets Dashboard**: new bound script `SheetsDashboard.gs`, installed into the **same Apps Script project**. Creates/refreshes a `Dashboard` worksheet, charts sourced from `DailySummary` and `MonthlySummary`, plus `HealthDailySummary`.
- **Looker Studio**: read-only Google Sheets connectors pointed at the **same workbook**, one connector per data worksheet.

There is no independent ingestion or duplicated raw event store.

## First-time setup — requires access to the actual Google account

1. Open the existing CR8806 Google Sheets workbook → **Extensions → Apps Script**.
2. Add a Script file named **SheetsDashboard** (Apps Script automatically adds `.gs`). Paste the current [SheetsDashboard.gs](SheetsDashboard.gs). Keep existing `Code.gs` and `Dashboard.html` untouched.
3. Save. From the Apps Script editor select `setupCr8806Dashboard` and click **Run**. Authorize access when prompted. The function creates the `Dashboard` and `HealthDailySummary` tabs, reads existing data, and adds daily/monthly charts.
4. Reload the workbook. Use **CR8806 Dashboard → Refresh dashboard**. Optionally choose **Enable 15-minute refresh** (installable trigger runs under the authorizing account). Setup itself does **not** create a trigger. A disabled trigger does not impact Router ingestion.
5. The Google Apps Script Web App deployment is unchanged by adding this file. There is **no need to redeploy or change Router Admin's URL** merely to create the Sheets dashboard.

### Data model

| Worksheet | Purpose | Key fields |
| --- | --- | --- |
| `RawSamples` (existing) | Short-lived raw router readings | sample_id, timestamp, cpu, ram_pct, temp_c, ping_ms, clients, clients_band |
| `DailySummary` (existing) | Daily traffic in GB | date, rx_gb, tx_gb, total_gb |
| `MonthlySummary` (existing) | Monthly traffic in GB | month, rx_gb, tx_gb, total_gb |
| `UnverifiedSamples` (existing) | Unverified ingestion rows | unchanged |
| `Dashboard` (new) | User-facing KPI worksheet with two embedded traffic charts | derived values only |
| `HealthDailySummary` (new) | Persisted daily hardware measurements for Looker | date, samples, CPU/RAM/temp/ping avg/max, clients_latest, observed reboots/gaps, last_sample_ts |

`HealthDailySummary` is derived from real, non-compacted readings and uses day keys supplied by the collector. Missing readings remain blank; observed gaps are not interpreted as confirmed outages. Existing `RawSamples` retention is 7 days; therefore historical health from *before installation* may be unavailable. The daily refresh must run regularly (15 minutes recommended) to record daily health before raw data is pruned. Re-running setup reconstructs the display layout but preserves the existing health-history sheet.

### Connect Looker Studio

1. Open https://lookerstudio.google.com/, create a report, choose **Google Sheets** as connector.
2. Select **the same CR8806 workbook** and a worksheet; use the first row as headers. Add data source.
3. Repeat for `DailySummary`, `MonthlySummary`, `HealthDailySummary` (and `RawSamples` only if short-lived detailed readings are required).
4. Set field types: dates as Date (or compatible YYYY-MM-DD parsing), CPU/RAM/temp/ping values as Number, clients and samples as Number, traffic as Number with GB labels.
5. Build a report with router health-by-day table, daily/monthly traffic bar charts, and device totals. Keep a visible “last updated” field where supported.
6. Restrict report/data-source access. Do **not** expose the workbook or ingestion/view tokens publicly. Looker access is cached and can lag behind the Web App; it is not a live monitoring endpoint.

**Important:** This repository cannot instantiate or authorize a Looker report in your Google account. The steps above require an authenticated user; no Looker URL is created by the script.

## Safe operation and rollback

- **No changes** to `doPost()`, existing collector tokens, `Code.gs`, schema of existing worksheets, or published Web App URL.
- The 15-minute trigger is **opt-in**. To remove it: **CR8806 Dashboard → Disable automatic refresh**. To reinstall, use Enable; duplicate triggers for the same handler are removed first.
- To roll back only the extra surface: disable the trigger, remove `SheetsDashboard.gs` from the Apps Script project. The existing ingestion/Web App continues. Do not delete `HealthDailySummary` until exporting retained history.
- The Sheets dashboard and Looker data source are different presentation layers; they are not independent source-of-truth stores.
- For initial verification, compare traffic totals with existing Web App for the same day/month, verify a new sample appears after Router sends it, verify 15-minute refresh, and review the health summary next day.
- If `HealthDailySummary` headers do not match the supported schema, the script stops rather than overwriting its rows.

## Known limitations

- This is an **implementation in GitHub**, not an installation into an actual Google Sheets workbook. Real Google Apps Script permissions, chart rendering, and Looker connections must be validated in the target account.
- Sheets formulas, chart refresh, Apps Script triggers, and Looker Studio connector caching have different refresh characteristics; do not expect all three surfaces to show identical values at the exact same second.
- Existing collectors may report client total that differs from a sum of connection-type buckets. The Web App visualizes the shortfall as Unclassified; the new Sheets dashboard lists raw bucket counts and preserves the raw reported overall total.
- There is no automatic backfill for health history older than available raw data.
