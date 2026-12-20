"""
The check engine. Each check type is one small function that looks at a table
and returns PASS / FAIL / BASELINE rows for the results log. Which checks run
on which table is decided by config/checks.yaml, not by this code.

The same rules are written as warehouse SQL in sql/templates/ (see generate_sql.py).
"""
from __future__ import annotations

from dataclasses import dataclass
from datetime import date, datetime, timedelta

import pandas as pd

PASS, FAIL, BASELINE = "PASS", "FAIL", "BASELINE"


@dataclass
class Context:
    run_date: date
    run_ts: datetime
    tables: dict[str, pd.DataFrame]
    last_modified: dict[str, datetime]
    history: pd.DataFrame          # all earlier results
    allowed: dict[tuple[str, str], set]
    defaults: dict

    def prev(self, check: str, table: str, field: str = "", n: int = 1) -> list[float]:
        """Most recent earlier values for this check/table/field (newest first)."""
        h = self.history
        if h.empty:
            return []
        h = h[(h.check_type == check) & (h.table_name == table) & (h.field == field) & (h.run_date < self.run_date)]
        return h.sort_values("run_ts", ascending=False)["value_found"].head(n).tolist()


def row(ctx, check, name, table, result, value, threshold, details, field=""):
    return {"run_ts": ctx.run_ts, "run_date": ctx.run_date, "check_type": check, "check_name": name,
            "table_name": table, "field": field, "result": result, "value_found": float(value),
            "threshold": threshold, "details": details}


def new_issues_rule(value, prev):
    """For counts of known-bad rows: pass at zero, otherwise fail only when the count grows."""
    if value == 0:
        return PASS
    if not prev:
        return BASELINE
    return FAIL if value > prev[0] else PASS


def _blank(s: pd.Series) -> pd.Series:
    return s.isna() | (s.astype(str).str.strip() == "")


# ---------------------------------------------------------------- freshness
def freshness(ctx, table, df, p):
    limit = p.get("hours", ctx.defaults["freshness_hours"])
    hours = int((ctx.run_ts - ctx.last_modified[table]).total_seconds() // 3600)
    return [row(ctx, "freshness", "Refreshed on time", table, PASS if hours <= limit else FAIL, hours,
                f"<= {limit} hours", f"Last refreshed {ctx.last_modified[table]:%b %d %I:%M %p}")]


# ---------------------------------------------------------------- volume
def volume(ctx, table, df, p):
    d, n = ctx.defaults, len(df)
    spike, flat = p.get("spike_factor", d["volume_spike_factor"]), p.get("flat_runs", d["volume_flat_runs"])
    hist = ctx.prev("volume_growth", table, n=8)
    if len(hist) < flat:
        g = BASELINE
        det = "Building history"
    else:
        changes = [abs(a - b) for a, b in zip(hist, hist[1:])]
        avg = sum(changes) / len(changes) if changes else 0
        stalled = all(v == n for v in hist[:flat])
        spiked = avg > 0 and abs(n - hist[0]) > spike * avg
        g = FAIL if stalled or spiked else PASS
        det = f"Change vs last run: {n - hist[0]:+,.0f}; usual change about {avg:,.0f}"
    out = [row(ctx, "volume_growth", "Volume: normal growth", table, g, n,
               f"Moves within {flat} runs; change under {spike}x usual", det)]
    tol = p.get("shrink_tolerance_pct", d["shrink_tolerance_pct"])
    last = ctx.prev("volume_shrink", table)
    s = BASELINE if not last else (FAIL if n < last[0] * (1 - tol / 100) else PASS)
    out.append(row(ctx, "volume_shrink", "Volume: didn't shrink", table, s, n, f"No drop over {tol}%",
                   "First run" if not last else f"Last run: {last[0]:,.0f} rows"))
    return out


# ---------------------------------------------------------------- uniqueness
def duplicates(ctx, table, df, p):
    key = p["key"]
    extra = int(df.duplicated(subset=key).sum())
    return [row(ctx, "duplicates", "No new duplicates", table, new_issues_rule(extra, ctx.prev("duplicates", table)),
                extra, "Duplicate rows on the key don't increase", "Key: " + " + ".join(key))]


# ---------------------------------------------------------------- completeness
def completeness(ctx, table, df, p):
    limit = p.get("max_blank_pct", ctx.defaults["max_blank_pct"])
    pct = {f: 100 * _blank(df[f]).mean() for f in p["fields"]}
    worst = max(pct.values())
    return [row(ctx, "completeness", "Required fields filled in", table, PASS if worst <= limit else FAIL,
                round(worst, 2), f"At most {limit}% blank", ", ".join(f"{f} {v:.1f}%" for f, v in pct.items()))]


# ---------------------------------------------------------------- validity
def date_range(ctx, table, df, p):
    floor = pd.Timestamp(ctx.defaults["earliest_date"])
    today = pd.Timestamp(ctx.run_date)
    bad = pd.Series(False, index=df.index)
    for f in p.get("past", []):
        x = pd.to_datetime(df[f])
        bad |= x.notna() & ((x < floor) | (x > today))
    for f, days in p.get("future_days", {}).items():
        x = pd.to_datetime(df[f])
        bad |= x.notna() & ((x < floor) | (x > today + pd.Timedelta(days=days)))
    n = int(bad.sum())
    cols = p.get("past", []) + list(p.get("future_days", {}))
    return [row(ctx, "date_range", "Dates make sense", table, new_issues_rule(n, ctx.prev("date_range", table)), n,
                "No new dates out of range", "Fields: " + ", ".join(cols))]


def allowed_values(ctx, table, df, p):
    new = []
    for f in p["fields"]:
        vals = set(df[f].fillna("(blank)").unique())
        new += [f"{f} = {v}" for v in sorted(vals - ctx.allowed.get((table, f), set()))]
    return [row(ctx, "allowed_values", "Values on the approved list", table, FAIL if new else PASS, len(new),
                "No unapproved values", "New: " + "; ".join(new[:5]) if new else "No new values")]


def category_drift(ctx, table, df, p):
    since = pd.Timestamp(ctx.run_date) - pd.Timedelta(days=p.get("window_days", 365))
    recent = df[pd.to_datetime(df[p["date_field"]]) >= since]
    items = recent.drop_duplicates(subset=p["distinct_on"])
    share = 100 * _blank(items[p["field"]]).mean() if len(items) else 0
    hist = ctx.prev("category_drift", table, n=7)
    factor = p.get("factor", ctx.defaults["drift_factor"])
    avg = sum(hist) / len(hist) if hist else 0
    res = BASELINE if len(hist) < 3 else (FAIL if share > factor * avg and share > 1 else PASS)
    return [row(ctx, "category_drift", "Unclassified share stays normal", table, res, round(share, 2),
                f"Under {factor}x the 7-run average", f"{share:.1f}% have no {p['field']}")]


# ---------------------------------------------------------------- consistency
def date_order(ctx, table, df, p):
    seq = p["sequence"]
    bad = pd.Series(False, index=df.index)
    for a, b in zip(seq, seq[1:]):
        bad |= pd.to_datetime(df[b]) < pd.to_datetime(df[a])
    n = int(bad.sum())
    return [row(ctx, "date_order", "Dates in the right order", table, new_issues_rule(n, ctx.prev("date_order", table)),
                n, "No new out-of-order dates", " <= ".join(seq))]


def funnel_order(ctx, table, df, p):
    skipped = df[p["requires"]].isna()
    later = pd.Series(False, index=df.index)
    for f in p["then"]:
        later |= ~_blank(df[f]) & (df[f] != p.get("empty_decision", ""))
    n = int((skipped & later).sum())
    return [row(ctx, "funnel_order", "Funnel steps in order", table, new_issues_rule(n, ctx.prev("funnel_order", table)),
                n, "No new skipped steps", f"{', '.join(p['then'])} present without {p['requires']}")]


# ---------------------------------------------------------------- integrity
def reconciliation(ctx, table, df, p):
    parts = sum(len(ctx.tables[t]) for t in p["parts"])
    return [row(ctx, "reconciliation", "Parts add up", table, PASS if parts == len(df) else FAIL, len(df),
                f"= {parts:,} (sum of parts)", " + ".join(p["parts"]))]


def join_coverage(ctx, table, df, p):
    linked = (df[p["linked_if_any"]] > 0).any(axis=1)
    pct = 100 * linked.mean()
    drop = p.get("coverage_drop_pct", ctx.defaults["coverage_drop_pct"])
    last = ctx.prev("join_coverage", table)
    res = BASELINE if not last else (FAIL if pct < last[0] * (1 - drop / 100) else PASS)
    return [row(ctx, "join_coverage", "Joins still match", table, res, round(pct, 2),
                f"Match rate not down over {drop}%", f"{pct:.1f}% of rows linked to {' or '.join(p['linked_if_any'])}")]


CHECKS = {f.__name__: f for f in [freshness, volume, duplicates, completeness, date_range, allowed_values,
                                    category_drift, date_order, funnel_order, reconciliation, join_coverage]}


def run_all(config: dict, ctx: Context) -> list[dict]:
    results = []
    for table, spec in config["tables"].items():
        df = ctx.tables[table]
        for check, params in spec["checks"].items():
            results += CHECKS[check](ctx, table, df, params or {})
    return results
