"""
Turn config/checks.yaml into one warehouse script: sql/bigquery/dq_daily.sql.

Each check type has a SQL template in sql/templates/. This script fills them in
for every table in the config, so adding a table or a check means editing the
YAML, not writing SQL. The output is BigQuery SQL; for Snowflake, Redshift or
Postgres, the templates need small syntax changes (date functions, table metadata).

Usage:  python sql/generate_sql.py
"""
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parents[1]
TPL = ROOT / "sql" / "templates"
cfg = yaml.safe_load((ROOT / "config" / "checks.yaml").read_text())
d, project = cfg["defaults"], cfg["project"]
results = f"{project}.{cfg['results_table']}"
allowed = f"{project}.{cfg['allowed_values_table']}"


def tpl(name):
    return (TPL / f"{name}.sql").read_text()


def blank(f):
    return f"IFNULL(TRIM(CAST({f} AS STRING)), '') = ''"


blocks = []
for table, spec in cfg["tables"].items():
    dataset, table_id = table.split(".")
    base = dict(results=results, project=project, table=table, dataset=dataset, table_id=table_id, allowed=allowed)
    prev = lambda check: tpl("_prev").format(results=results, check=check, table=table).strip()
    for check, p in spec["checks"].items():
        p = p or {}
        if check == "freshness":
            sql = tpl("freshness").format(**base, hours=p.get("hours", d["freshness_hours"]))
        elif check == "volume":
            sql = tpl("volume").format(**base, flat=d["volume_flat_runs"], spike=d["volume_spike_factor"],
                                       tol=d["shrink_tolerance_pct"], prev_shrink=prev("volume_shrink"))
        elif check == "duplicates":
            sql = tpl("duplicates").format(**base, key_cols=", ".join(p["key"]), key_desc=" + ".join(p["key"]),
                                           prev=prev("duplicates"))
        elif check == "completeness":
            cols = [f"blank_{f}" for f in p["fields"]]
            pcts = ",\n         ".join(f"100 * SAFE_DIVIDE(COUNTIF({blank(f)}), COUNT(*)) AS blank_{f}" for f in p["fields"])
            details = ", ', ', ".join(f"FORMAT('{f} %.1f%%', blank_{f})" for f in p["fields"])
            limit = p.get("max_blank_pct", d["max_blank_pct"])
            sql = tpl("completeness").format(**base, blank_pcts=pcts, blank_cols=", ".join(cols) if len(cols) > 1 else f"{cols[0]}, {cols[0]}",
                                             limit=limit, blank_details=details)
        elif check == "date_range":
            conds = [f"DATE({f}) < DATE '{d['earliest_date']}' OR DATE({f}) > CURRENT_DATE()" for f in p.get("past", [])]
            conds += [f"DATE({f}) < DATE '{d['earliest_date']}' OR DATE({f}) > DATE_ADD(CURRENT_DATE(), INTERVAL {n} DAY)"
                      for f, n in p.get("future_days", {}).items()]
            fields = p.get("past", []) + list(p.get("future_days", {}))
            sql = tpl("date_range").format(**base, bad_date_conditions="\n         OR ".join(f"({c})" for c in conds),
                                           date_fields=", ".join(fields), prev=prev("date_range"))
        elif check == "allowed_values":
            dv = "\n  UNION ALL\n  ".join(
                f"SELECT DISTINCT '{f}' AS field, IFNULL(CAST({f} AS STRING), '(blank)') AS value FROM `{project}.{table}`"
                for f in p["fields"])
            sql = tpl("allowed_values").format(**base, distinct_values=dv)
        elif check == "category_drift":
            item = "CONCAT(" + ", '|', ".join(f"CAST({c} AS STRING)" for c in p["distinct_on"]) + ")"
            sql = tpl("category_drift").format(**base, field=p["field"], item=item, date_field=p["date_field"],
                                               window=p.get("window_days", 365), factor=d["drift_factor"])
        elif check == "date_order":
            seq = p["sequence"]
            conds = " OR ".join(f"{b} < {a}" for a, b in zip(seq, seq[1:]))
            sql = tpl("date_order").format(**base, order_conditions=conds, sequence_desc=" <= ".join(seq), prev=prev("date_order"))
        elif check == "funnel_order":
            empty = p.get("empty_decision", "")
            later = " OR ".join(f"IFNULL(TRIM(CAST({f} AS STRING)), '') NOT IN ('', '{empty}')" for f in p["then"])
            sql = tpl("funnel_order").format(**base, requires=p["requires"], later_conditions=later,
                                             then_desc=", ".join(p["then"]), prev=prev("funnel_order"))
        elif check == "reconciliation":
            parts = " + ".join(f"(SELECT COUNT(*) FROM `{project}.{t}`)" for t in p["parts"])
            sql = tpl("reconciliation").format(**base, parts_sum=parts, parts_desc=" + ".join(p["parts"]))
        elif check == "join_coverage":
            cond = " OR ".join(f"IFNULL({f}, 0) > 0" for f in p["linked_if_any"])
            sql = tpl("join_coverage").format(**base, linked_condition=cond, linked_desc=" or ".join(p["linked_if_any"]),
                                              drop=d["coverage_drop_pct"], prev=prev("join_coverage"))
        blocks.append(sql.strip())

header = f"""-- =====================================================================
-- Data Quality Watchdog: daily checks (GENERATED from config/checks.yaml)
-- Run as a scheduled query once a day, after the nightly loads finish.
-- Do not edit by hand: change the YAML and run  python sql/generate_sql.py
-- =====================================================================

-- A re-run on the same day replaces that day's results
DELETE FROM `{results}` WHERE run_date = CURRENT_DATE();
"""
out = ROOT / "sql" / "bigquery" / "dq_daily.sql"
out.write_text(header + "\n\n" + "\n\n".join(blocks) + "\n")
print(f"Wrote {out.relative_to(ROOT)} ({len(blocks)} check blocks)")

# ---------- one-time setup script: results log + approved values seeded from today's data ----------
seed = []
for table, spec in cfg["tables"].items():
    for f in spec["checks"].get("allowed_values", {}).get("fields", []):
        seed.append(f"SELECT DISTINCT '{table}', '{f}', IFNULL(CAST({f} AS STRING), '(blank)') FROM `{project}.{table}`")
setup = f"""-- =====================================================================
-- One-time setup (GENERATED from config/checks.yaml)
-- =====================================================================
CREATE SCHEMA IF NOT EXISTS `{project}.{cfg['results_table'].split('.')[0]}`;

-- The results log: one row per check, per table, per day
CREATE TABLE IF NOT EXISTS `{results}` (
  run_ts      TIMESTAMP,
  run_date    DATE,
  check_type  STRING,   -- freshness, volume_growth, volume_shrink, duplicates, completeness, ...
  check_name  STRING,
  table_name  STRING,
  field       STRING,
  result      STRING,   -- PASS, FAIL or BASELINE (not enough history yet)
  value_found FLOAT64,
  threshold   STRING,
  details     STRING
)
PARTITION BY run_date;

-- Approved values for category fields, seeded with what exists today
CREATE TABLE IF NOT EXISTS `{allowed}` (table_name STRING, field STRING, value STRING);
INSERT INTO `{allowed}` (table_name, field, value)
{chr(10).join(('UNION DISTINCT' + chr(10) if i else '') + s for i, s in enumerate(seed))};
"""
(ROOT / "sql" / "bigquery" / "setup.sql").write_text(setup)
print("Wrote sql/bigquery/setup.sql")
