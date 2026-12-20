"""Charts for the README and LinkedIn, from data/dq_results.csv (synthetic data)."""
from pathlib import Path

import matplotlib.dates as mdates
import matplotlib.pyplot as plt
import pandas as pd
from matplotlib.colors import ListedColormap
from matplotlib.patches import FancyBboxPatch, Patch

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "docs" / "img"
OUT.mkdir(parents=True, exist_ok=True)

INK, INK2, GRID, AXIS = "#191919", "#666666", "#e7e7e7", "#c2c2c2"
GOOD, CRITICAL, NEUTRAL, BLUE = "#0aac23", "#dc3c3d", "#d9d9d9", "#257de0"
NOTE = "Synthetic data generated for this demo. No real records."
plt.rcParams.update({"font.family": "DejaVu Sans", "font.size": 10, "text.color": INK, "axes.labelcolor": INK2,
                     "xtick.color": INK2, "ytick.color": INK2, "axes.edgecolor": AXIS, "savefig.dpi": 200})

ORDER = [  # check type -> label, in pipeline order of concern
    ("freshness", "Freshness: refreshed on time"), ("volume_growth", "Volume: normal growth"),
    ("volume_shrink", "Volume: didn't shrink"), ("duplicates", "Uniqueness: no new duplicates"),
    ("completeness", "Completeness: required fields"), ("date_range", "Validity: dates in range"),
    ("allowed_values", "Validity: approved values"), ("category_drift", "Validity: unclassified share"),
    ("date_order", "Consistency: date order"), ("funnel_order", "Consistency: funnel steps"),
    ("reconciliation", "Integrity: parts add up"), ("join_coverage", "Integrity: joins still match"),
]
r = pd.read_csv(ROOT / "data" / "dq_results.csv", parse_dates=["run_date"])
days = sorted(r["run_date"].unique())


def style(ax):
    for s in ("top", "right"):
        ax.spines[s].set_visible(False)
    ax.grid(axis="y", color=GRID, lw=0.8)
    ax.set_axisbelow(True)


# ---------- 1. status grid ----------
rank = {"PASS": 0, "BASELINE": 1, "FAIL": 2}
worst = (r.assign(s=r["result"].map(rank)).groupby(["check_type", "run_date"])["s"].max().unstack()
          .reindex(index=[c for c, _ in ORDER], columns=days))
fig, ax = plt.subplots(figsize=(13, 5.8))
ax.imshow(worst.values, aspect="auto", cmap=ListedColormap([GOOD, NEUTRAL, CRITICAL]), vmin=0, vmax=2,
          interpolation="nearest")
ax.set_yticks(range(len(ORDER)), [lbl for _, lbl in ORDER])
ticks = list(range(0, len(days), 5))
ax.set_xticks(ticks, [pd.Timestamp(days[i]).strftime("%b %d") for i in ticks])
ax.set_xticks([x - 0.5 for x in range(len(days) + 1)], minor=True)
ax.set_yticks([y - 0.5 for y in range(len(ORDER) + 1)], minor=True)
ax.grid(which="minor", color="white", lw=2)
ax.tick_params(which="minor", length=0)
for s in ax.spines.values():
    s.set_visible(False)
for (i, j), v in pd.DataFrame(worst.values).stack().items():
    if v == 2:
        ax.text(j, i, "✕", ha="center", va="center", color="white", fontsize=8, fontweight="bold")
fig.suptitle("Daily data quality checks on a 6-table pipeline: every planted incident was caught",
             x=0.01, ha="left", fontsize=13, fontweight="bold")
fig.legend(handles=[Patch(color=GOOD, label="PASS"), Patch(color=CRITICAL, label="FAIL (✕)"),
                    Patch(color=NEUTRAL, label="BASELINE (building history)")],
           loc="upper left", bbox_to_anchor=(0.01, 0.94), ncol=3, frameon=False, fontsize=9)
fig.text(0.01, 0.01, NOTE + " Each cell shows the worst result across tables for that check on that day.",
         color=INK2, fontsize=8)
fig.tight_layout(rect=(0, 0.03, 1, 0.9))
fig.savefig(OUT / "status_grid.png", facecolor="white")
plt.close(fig)

# ---------- 2. two incidents up close ----------
rc = r[r["check_type"] == "volume_shrink"].pivot(index="run_date", columns="table_name", values="value_found")
fig, axes = plt.subplots(1, 2, figsize=(12, 3.8))
for ax, table, title, day, label, off in [
    (axes[0], "raw.events", "Event registrations: load stalled 3 nights", "2026-09-15",
     "Stall flagged\n(freshness, volume)", (15, -38)),
    (axes[1], "raw.inquiries", "Inquiries: partial reload dropped ~4% of rows", "2026-09-21",
     "Drop flagged\n(volume checks)", (-100, 4)),
]:
    s = rc[table]
    ax.plot(s.index, s.values, color=BLUE, lw=2)
    d = pd.Timestamp(day)
    ax.scatter([d], [s.loc[d]], s=60, color=CRITICAL, zorder=3, edgecolor="white", lw=2)
    ax.annotate(label, (d, s.loc[d]), xytext=off, textcoords="offset points", fontsize=9,
                arrowprops=dict(arrowstyle="-", color=INK2, lw=0.8))
    ax.set_title(title, loc="left", fontsize=11, fontweight="bold")
    ax.set_ylabel("Rows in table")
    ax.yaxis.set_major_formatter(plt.FuncFormatter(lambda v, _: f"{v/1000:.1f}k"))
    ax.xaxis.set_major_formatter(mdates.DateFormatter("%b %d"))
    style(ax)
fig.text(0.01, 0.01, NOTE, color=INK2, fontsize=8)
fig.tight_layout(rect=(0, 0.05, 1, 1))
fig.savefig(OUT / "incidents_closeup.png", facecolor="white")
plt.close(fig)

# ---------- 3. pipeline diagram: where each check sits ----------
fig, ax = plt.subplots(figsize=(13, 5.2))
ax.set_xlim(0, 13); ax.set_ylim(0, 6); ax.axis("off")
cols = [
    (0.2, "Systems", ["Inquiry forms", "Events platform", "Application portals"], None),
    (2.8, "Source tables", ["Loaded nightly", "e.g. inquiries,", "event registrations,", "applications"],
     ["Freshness", "Volume", "Duplicates", "Completeness", "Valid dates & values"]),
    (5.6, "Combined tables", ["Sources merged", "e.g. all applications", "(degree + course)"],
     ["Parts add up", "Date order", "Funnel steps", "Approved values"]),
    (8.4, "Joined table", ["One row per person,", "what dashboards read", "e.g. contact summary"],
     ["Joins still match", "Freshness", "Volume"]),
    (11.0, "Dashboards", ["Looker Studio", "or any BI tool"], None),
]
for x, title, lines, checks in cols:
    ax.add_patch(FancyBboxPatch((x, 3.2), 1.9, 2.3, boxstyle="round,pad=0.02,rounding_size=0.12",
                                fc="#f3f7fd", ec=BLUE, lw=1.4))
    ax.text(x + 0.95, 5.15, title, ha="center", fontsize=11, fontweight="bold")
    for k, ln in enumerate(lines):
        ax.text(x + 0.95, 4.65 - 0.33 * k, ln, ha="center", fontsize=9, color=INK2)
    if checks:
        ax.add_patch(FancyBboxPatch((x, 0.35), 1.9, 2.35, boxstyle="round,pad=0.02,rounding_size=0.12",
                                    fc="#fff", ec=AXIS, lw=1, ls="--"))
        ax.text(x + 0.95, 2.4, "Checks here", ha="center", fontsize=9, fontweight="bold", color=INK)
        for k, c in enumerate(checks):
            ax.text(x + 0.15, 2.0 - 0.33 * k, "✓ " + c, fontsize=8.8, color=INK)
        ax.annotate("", (x + 0.95, 2.72), (x + 0.95, 3.18), arrowprops=dict(arrowstyle="-", color=AXIS, lw=1, ls="--"))
for (x, *_), (x2, *__) in zip(cols, cols[1:]):
    ax.annotate("", (x2 - 0.05, 4.35), (x + 1.95, 4.35), arrowprops=dict(arrowstyle="-|>", color=INK2, lw=1.4))
ax.text(11.95, 2.2, "Results log\n(PASS / FAIL)", ha="center", fontsize=9.5, fontweight="bold")
ax.text(11.95, 1.25, "→ dashboard of check status\n→ same-day alert email\n→ weekly AI summary", ha="center",
        fontsize=8.8, color=INK2)
fig.suptitle("Where the checks sit in the pipeline", x=0.01, ha="left", fontsize=13, fontweight="bold")
fig.tight_layout(rect=(0, 0, 1, 0.95))
fig.savefig(OUT / "pipeline.png", facecolor="white")
plt.close(fig)
print("Charts written to", OUT)
