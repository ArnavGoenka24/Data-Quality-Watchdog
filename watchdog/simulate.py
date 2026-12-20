"""
Demo: run the Watchdog on a fake data platform for 45 days.

Each simulated day:
  02:00  nightly load adds new rows to the raw tables
  02:30  reporting and analytics tables are rebuilt from them
  13:00  the checks in config/checks.yaml run and append to the results log

Nine common pipeline failures are planted on specific days so you can see
which check catches each one. Writes data/dq_results.csv.

Usage:  python watchdog/simulate.py
"""
from __future__ import annotations

from datetime import datetime, time, timedelta
from pathlib import Path

import pandas as pd
import yaml

from checks import Context, run_all
from fake_platform import FakePlatform

ROOT = Path(__file__).resolve().parents[1]
CONFIG = yaml.safe_load((ROOT / "config" / "checks.yaml").read_text())
DAYS = 45

INCIDENTS = {
    8:  ("Inquiry load skipped two nights", "raw.inquiries"),
    14: ("Event registration load stalled for three nights", "raw.events"),
    20: ("Partial reload dropped about 4% of inquiries", "raw.inquiries"),
    26: ("A batch of event registrations loaded twice", "raw.events"),
    29: ("Joined table broke: contacts lost their links for a day", "analytics.contact_summary"),
    31: ("New program name not on the approved list (approved two days later)", "reporting.applications"),
    35: ("Combined applications table built before the course load finished", "reporting.applications"),
    39: ("Event dates typed as year 2099", "raw.events"),
    42: ("Event tagging stopped for recent events", "raw.events"),
}


def main() -> None:
    p = FakePlatform()
    start = p.today
    allowed = {}
    for table, spec in CONFIG["tables"].items():
        for f in spec["checks"].get("allowed_values", {}).get("fields", []):
            src = p.raw[table] if table in p.raw else pd.concat(
                [p.raw["raw.applications_degree"], p.raw["raw.applications_course"]])
            allowed[(table, f)] = set(src[f].fillna("(blank)").unique())

    history = pd.DataFrame()
    for day in range(1, DAYS + 1):
        p.today = start + timedelta(days=day)
        load_at = datetime.combine(p.today, time(2, 0))
        course_before = p.raw["raw.applications_course"].copy()

        for t in p.raw:
            if t == "raw.inquiries" and day in (8, 9):
                continue
            if t == "raw.events" and day in (14, 15, 16):
                continue
            p.load(t, load_at, scale=4.0 if (t == "raw.events" and day == 17) else 1.0)

        # ---- planted incidents in the raw layer ----
        s = p.raw["raw.events"]
        if day == 20:
            p.raw["raw.inquiries"] = p.raw["raw.inquiries"].sample(frac=0.96, random_state=day).reset_index(drop=True)
        if day == 26:
            p.raw["raw.events"] = pd.concat([s, s.tail(300).sample(50, random_state=day)], ignore_index=True)
        if day >= 31:
            d = p.raw["raw.applications_degree"]
            d.loc[d.tail(30).index[: 10 if day == 31 else 2], "program"] = "Data Science (Hybrid)"
        if day == 33:
            allowed[("reporting.applications", "program")].add("Data Science (Hybrid)")
        if day == 39:
            idx = s.tail(250).sample(20, random_state=day).index
            s.loc[idx, "event_date"] = [x.replace(year=2099) for x in s.loc[idx, "event_date"]]
        if day >= 42:
            recent = pd.to_datetime(s["event_date"]) >= pd.Timestamp(p.today - timedelta(days=120))
            s.loc[recent & (s["event_name"].str.len() % 3 == 0), "event_type"] = None

        tables = p.build_downstream(datetime.combine(p.today, time(2, 30)),
                                    course_input=course_before if day == 35 else None,
                                    broken_join=(day == 29))

        ctx = Context(run_date=p.today, run_ts=datetime.combine(p.today, time(13, 0)), tables=tables,
                      last_modified=p.last_modified, history=history, allowed=allowed, defaults=CONFIG["defaults"])
        today = pd.DataFrame(run_all(CONFIG, ctx))
        history = pd.concat([history, today], ignore_index=True)
        fails = today[today.result == "FAIL"]
        note = f"   <- planted: {INCIDENTS[day][0]}" if day in INCIDENTS else ""
        print(f"Day {day:2d}  {p.today}  checks: {len(today)}  FAIL: {len(fails)}{note}")

    out = ROOT / "data"
    out.mkdir(exist_ok=True)
    history.to_csv(out / "dq_results.csv", index=False)
    pd.DataFrame([{"day": d, "date": start + timedelta(days=d), "incident": a, "table": t}
                  for d, (a, t) in INCIDENTS.items()]).to_csv(out / "planted_incidents.csv", index=False)
    for name, df in tables.items():
        df.head(100).to_csv(out / f"sample_{name.replace('.', '__')}.csv", index=False)
    print(f"\nWrote {len(history):,} results to data/dq_results.csv")


if __name__ == "__main__":
    main()
