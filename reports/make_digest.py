"""
Build the Monday digest email as an HTML file from data/dq_results.csv.

In production, apps_script/alerts.gs sends this email and Gemini writes the
"What it likely means" column. Here those lines come from simple templates so
the demo runs offline with no API keys.

Usage:  python reports/make_digest.py [--week-ending 2026-10-11]
"""
import argparse
import html
from pathlib import Path

import pandas as pd

ROOT = Path(__file__).resolve().parents[1]

EXPLAIN = {
    "freshness": "The table was not refreshed in the last day, so dashboards are showing stale numbers. Check whether last night's load job ran.",
    "volume_growth": "Row count moved in an unusual way (stuck, or a jump far outside the normal daily change). Check the load job and whether a backlog was replayed.",
    "volume_shrink": "The table got smaller, which should not happen for an append-only table. Check for a partial reload or an accidental delete.",
    "duplicates": "More rows now share the same business key than before, so counts will be inflated. Check whether a batch was loaded twice.",
    "completeness": "Too many required fields are blank. Check the source form or the field mapping.",
    "date_range": "New dates fall outside a sensible range (for example typos like year 2099). Find and correct the rows at the source.",
    "allowed_values": "A value appeared that is not on the approved list. If it is a real new category, approve it; if it is a typo, fix it at the source.",
    "category_drift": "The share of rows with no category jumped, so breakdowns will undercount. Check whether tagging stopped upstream.",
    "date_order": "Some later steps are dated before earlier ones. Check how the dates are captured.",
    "funnel_order": "Some records show a later funnel step without the earlier one. Check for missing updates.",
    "reconciliation": "The combined table does not equal the sum of its source tables. It was probably rebuilt before every source finished loading; re-run the rebuild.",
    "join_coverage": "Far fewer rows matched across tables than before, so linked metrics will drop. Check the join key for a type or format change.",
}


def fmt(v):
    return f"{v:,.0f}" if float(v).is_integer() else f"{v:,.2f}"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--week-ending", default="2026-10-11")
    a = ap.parse_args()
    r = pd.read_csv(ROOT / "data" / "dq_results.csv", parse_dates=["run_date"])
    end = pd.Timestamp(a.week_ending)
    wk = r[(r.run_date > end - pd.Timedelta(days=7)) & (r.run_date <= end)]
    fails = wk[wk.result == "FAIL"].sort_values(["run_date", "table_name"])
    send_day = (end + pd.Timedelta(days=1)).strftime("%a %b %d, %Y")

    rows = "".join(
        f"<tr><td>{f.run_date:%b %d}</td><td>{html.escape(f.check_name)}</td><td><code>{f.table_name}</code></td>"
        f"<td style='text-align:right'>{fmt(f.value_found)}</td><td>{html.escape(f.threshold)}</td>"
        f"<td>{html.escape(str(f.details))}</td><td>{EXPLAIN[f.check_type]}</td></tr>"
        for f in fails.itertuples())
    by_table = wk.groupby("table_name").result.apply(lambda s: (s == "FAIL").sum())
    health = "".join(
        f"<tr><td><code>{t}</code></td><td style='color:{'#dc3c3d' if n else '#0aac23'};font-weight:bold'>"
        f"{'FAIL x' + str(n) if n else 'All passed'}</td></tr>" for t, n in by_table.items())

    page = f"""<!DOCTYPE html>
<html><head><meta charset="utf-8"><title>DQ Watchdog weekly digest</title>
<style>
 body{{font-family:Arial,Helvetica,sans-serif;color:#191919;max-width:980px;margin:24px auto;padding:0 16px;font-size:14px}}
 .hdr{{border:1px solid #e7e7e7;border-radius:8px;padding:12px 16px;background:#fafafa;margin-bottom:16px;font-size:13px;color:#666}}
 table{{border-collapse:collapse;width:100%;font-size:12.5px;margin:8px 0 20px}}
 th{{background:#257de0;color:#fff;text-align:left;padding:7px}} td{{padding:7px;border-bottom:1px solid #e7e7e7;vertical-align:top}}
 .big{{font-size:26px;font-weight:bold}} .note{{color:#666;font-size:12px}}
</style></head><body>
<div class="hdr"><b>From:</b> Data Quality Watchdog &lt;alerts@example.com&gt;<br>
<b>To:</b> analytics-team@example.com<br><b>Sent:</b> {send_day}, 9:00 AM<br>
<b>Subject:</b> DQ Watchdog weekly digest: {len(fails)} failure(s)</div>
<p>Hi team, here is last week's data quality summary ({(end - pd.Timedelta(days=6)):%b %d} to {end:%b %d}).</p>
<p><span class="big">{len(wk):,}</span> checks run &nbsp;·&nbsp; <span class="big" style="color:#dc3c3d">{len(fails)}</span> failed
&nbsp;·&nbsp; <span class="big">{wk.table_name.nunique()}</span> tables watched</p>
<h3>What failed and what to do</h3>
<table><tr><th>Day</th><th>Check</th><th>Table</th><th>Value</th><th>Threshold</th><th>Details</th><th>What it likely means</th></tr>
{rows or "<tr><td colspan=7>All checks passed. Nothing to do this week.</td></tr>"}</table>
<h3>Health by table</h3>
<table style="width:auto"><tr><th>Table</th><th>Last 7 days</th></tr>{health}</table>
<p>Full history: <a href="#">Looker Studio data quality dashboard</a></p>
<p class="note">Synthetic data generated for this demo. In production the "What it likely means" column is written
by Gemini (BigQuery AI.GENERATE) from the check result; here it uses fixed templates.</p>
</body></html>"""
    out = ROOT / "docs" / "sample_weekly_digest.html"
    out.write_text(page)
    print(f"Wrote {out.relative_to(ROOT)}: {len(fails)} failures in week ending {end:%Y-%m-%d}")


if __name__ == "__main__":
    main()
