"""
A fake data platform for the demo.

Pretends to be a university's marketing and recruitment data: inquiry forms,
event registrations, and applications from two portals (degree and course).
Every value is generated. Each simulated night, new rows "arrive" in the source
(raw) tables, then the combined and joined tables are rebuilt from them.
"""
from __future__ import annotations

import string
import zlib
from datetime import date, datetime, time, timedelta

import numpy as np
import pandas as pd

DEGREE_PROGRAMS = ["Data Science", "Business Analytics", "Product Management", "Cybersecurity",
                   "Digital Marketing", "Finance", "Supply Chain", "Healthcare Management"]
COURSE_PROGRAMS = ["Intro to Python", "SQL Fundamentals", "Data Visualization", "UX Design",
                   "Project Management Essentials", "Machine Learning Basics"]
TERMS = ["Spring 2026", "Fall 2026", "Spring 2027", "Fall 2027"]
DECISIONS = ["Accepted", "Declined", "Waitlisted"]
SOURCES = ["Search ad", "Social ad", "Newsletter", "Organic search", "Referral", "Partner site"]
CHANNELS = ["paid", "organic", "email", "referral"]
FORMS = ["Request info", "Download brochure", "Chat", "Book a call"]
EVENTS = {  # event name -> its event type
    "Live Info Session": "Info session", "Open House": "Open house", "Career Webinar": "Webinar",
    "Ask an Instructor": "Webinar", "Virtual Fair": "Fair", "New Student Welcome": "Welcome event",
}


def _ids(rng, n, prefix):
    alphabet = np.array(list(string.ascii_uppercase + string.digits))
    return [prefix + "".join(rng.choice(alphabet, 7)) for _ in range(n)]


def _event_type(name: str, event_date: date) -> str | None:
    """Each event keeps one type; about 3% of events are never tagged."""
    return None if zlib.crc32(f"{name}{event_date}".encode()) % 100 < 3 else EVENTS[name]


class FakePlatform:
    def __init__(self, seed: int = 11, start: date = date(2026, 9, 1)):
        self.rng = np.random.default_rng(seed)
        self.today = start
        self.contacts = self._contacts(18_000)
        deg = self.contacts.sample(frac=0.65, random_state=seed)
        crs = self.contacts.drop(deg.index).sample(frac=0.9, random_state=seed)
        self.raw = {
            "raw.inquiries": self._inquiries(self.rng.choice(self.contacts.contact_id, 28_000), 700),
            "raw.events": self._events(self.rng.choice(self.contacts.contact_id, 45_000), 700, 60),
            "raw.applications_degree": self._applications(deg, "Degree", DEGREE_PROGRAMS, 600),
            "raw.applications_course": self._applications(crs, "Course", COURSE_PROGRAMS, 600),
        }
        # a small, accepted backlog of old duplicate registrations
        s = self.raw["raw.events"]
        self.raw["raw.events"] = pd.concat([s, s.sample(90, random_state=seed)], ignore_index=True)
        t0 = datetime.combine(start, time(2, 0))
        self.last_modified = {t: t0 for t in self.raw}

    # ---------- row generators ----------
    def _contacts(self, n):
        return pd.DataFrame({"contact_id": _ids(self.rng, n, "C"),
                             "first_seen": [self.today - timedelta(days=int(d)) for d in self.rng.integers(0, 800, n)]})

    def _inquiries(self, contact_ids, back_days):
        n, r = len(contact_ids), self.rng
        return pd.DataFrame({
            "inquiry_id": _ids(r, n, "L"), "contact_id": contact_ids,
            "created_at": [self.today - timedelta(days=int(d)) for d in r.integers(0, back_days, n)],
            "form_type": r.choice(FORMS, n), "source": r.choice(SOURCES, n),
            "channel": r.choice(CHANNELS, n), "interest_program": r.choice(DEGREE_PROGRAMS + COURSE_PROGRAMS, n),
        })

    def _events(self, contact_ids, back_days, ahead_days):
        n, r = len(contact_ids), self.rng
        ev_date = [self.today + timedelta(days=int(o)) for o in r.integers(-back_days, ahead_days + 1, n)]
        name = r.choice(list(EVENTS), n)
        return pd.DataFrame({
            "registration_id": _ids(r, n, "S"), "contact_id": contact_ids, "event_name": name,
            "event_date": ev_date, "event_time": r.choice(["10:00", "13:00", "17:30"], n),
            "event_type": [_event_type(nm, d) for nm, d in zip(name, ev_date)],
            "registered_at": [min(d, self.today) - timedelta(days=int(x)) for d, x in zip(ev_date, r.integers(0, 21, n))],
        })

    def _applications(self, contacts, portal, programs, back_days):
        n, r = len(contacts), self.rng
        started = [max(fs, self.today - timedelta(days=int(d)))
                   for fs, d in zip(contacts.first_seen, r.integers(0, back_days, n))]
        submitted, decided, decision, term = [], [], [], []
        for s in started:
            sub = s + timedelta(days=int(r.integers(1, 45)))
            if r.random() > 0.7 or sub > self.today:
                submitted.append(None); decided.append(None); decision.append("Pending"); term.append(None); continue
            submitted.append(sub)
            dec = sub + timedelta(days=int(r.integers(7, 60)))
            if dec > self.today:
                decided.append(None); decision.append("Pending"); term.append(None); continue
            d = r.choice(DECISIONS, p=[0.55, 0.35, 0.10])
            decided.append(dec); decision.append(d)
            term.append(r.choice(TERMS) if d == "Accepted" else None)
        return pd.DataFrame({
            "application_id": _ids(r, n, "A"), "contact_id": contacts.contact_id.values, "portal": portal,
            "program": r.choice(programs, n), "started_at": started, "submitted_at": submitted,
            "decided_at": decided, "decision": decision, "start_term": term,
        })

    # ---------- nightly load ----------
    def load(self, table: str, when: datetime, scale: float = 1.0) -> None:
        r = self.rng
        if table == "raw.inquiries":
            new = self._inquiries(r.choice(self.contacts.contact_id, int(r.poisson(60 * scale))), 2)
        elif table == "raw.events":
            new = self._events(r.choice(self.contacts.contact_id, int(r.poisson(95 * scale))), 2, 45)
        else:
            people = self._contacts(int(r.poisson((30 if "degree" in table else 15) * scale)))
            self.contacts = pd.concat([self.contacts, people], ignore_index=True)
            new = self._applications(people, "Degree" if "degree" in table else "Course",
                                     DEGREE_PROGRAMS if "degree" in table else COURSE_PROGRAMS, 3)
        self.raw[table] = pd.concat([self.raw[table], new], ignore_index=True)
        self.last_modified[table] = when

    # ---------- transforms (reporting + analytics layers) ----------
    def build_downstream(self, when: datetime, course_input: pd.DataFrame | None = None,
                         broken_join: bool = False) -> dict[str, pd.DataFrame]:
        course = self.raw["raw.applications_course"] if course_input is None else course_input
        apps = pd.concat([self.raw["raw.applications_degree"], course], ignore_index=True)
        latest = apps.sort_values("started_at").groupby("contact_id", as_index=False).tail(1)
        summary = latest[["contact_id", "program", "started_at"]].rename(
            columns={"program": "latest_program", "started_at": "latest_started_at"})
        inquiries = self.raw["raw.inquiries"].groupby("contact_id").size().rename("inquiries")
        sign = self.raw["raw.events"].groupby("contact_id").size().rename("events")
        summary = summary.join(inquiries, on="contact_id").join(sign, on="contact_id").fillna({"inquiries": 0, "events": 0})
        if broken_join:
            summary[["inquiries", "events"]] = 0
        self.last_modified["reporting.applications"] = when
        self.last_modified["analytics.contact_summary"] = when + timedelta(minutes=30)
        return {**self.raw, "reporting.applications": apps, "analytics.contact_summary": summary}
