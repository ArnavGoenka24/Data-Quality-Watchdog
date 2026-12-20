-- =====================================================================
-- Data Quality Watchdog: daily checks (GENERATED from config/checks.yaml)
-- Run as a scheduled query once a day, after the nightly loads finish.
-- Do not edit by hand: change the YAML and run  python sql/generate_sql.py
-- =====================================================================

-- A re-run on the same day replaces that day's results
DELETE FROM `your-project.data_quality.dq_results` WHERE run_date = CURRENT_DATE();


-- Freshness: raw.inquiries
INSERT INTO `your-project.data_quality.dq_results`
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'freshness', 'Refreshed on time', 'raw.inquiries', '',
  IF(h <= 23, 'PASS', 'FAIL'), h, '<= 23 hours',
  CONCAT('Last refreshed ', FORMAT_TIMESTAMP('%b %d %I:%M %p', lm))
FROM (
  SELECT TIMESTAMP_MILLIS(last_modified_time) AS lm,
         TIMESTAMP_DIFF(CURRENT_TIMESTAMP(), TIMESTAMP_MILLIS(last_modified_time), HOUR) AS h
  FROM `your-project.raw.__TABLES__` WHERE table_id = 'inquiries'
);

-- Volume (normal growth): raw.inquiries
INSERT INTO `your-project.data_quality.dq_results`
WITH cur AS (SELECT row_count AS v FROM `your-project.raw.__TABLES__` WHERE table_id = 'inquiries'),
hist AS (
  SELECT value_found AS v, ROW_NUMBER() OVER (ORDER BY run_ts DESC) AS rn
  FROM `your-project.data_quality.dq_results` WHERE check_type = 'volume_growth' AND table_name = 'raw.inquiries' AND run_date < CURRENT_DATE()
),
agg AS (
  SELECT MAX(IF(rn = 1, v, NULL)) AS v1,
         COUNT(*) AS n_prev,
         COUNTIF(rn <= 3) AS n_flat_window,
         COUNT(DISTINCT IF(rn <= 3, v, NULL)) AS distinct_recent,
         AVG(ABS(chg)) AS avg_chg
  FROM (SELECT v, rn, v - LEAD(v) OVER (ORDER BY rn) AS chg FROM hist WHERE rn <= 8)
)
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'volume_growth', 'Volume: normal growth', 'raw.inquiries', '',
  CASE WHEN a.n_prev < 3 THEN 'BASELINE'
       WHEN a.distinct_recent = 1 AND c.v = a.v1 THEN 'FAIL'
       WHEN a.avg_chg > 0 AND ABS(c.v - a.v1) > 3 * a.avg_chg THEN 'FAIL'
       ELSE 'PASS' END,
  c.v, 'Moves within 3 runs; change under 3x usual',
  IF(a.n_prev < 3, 'Building history',
     FORMAT('Change vs last run: %+d; usual change about %d', CAST(c.v - a.v1 AS INT64), CAST(ROUND(IFNULL(a.avg_chg, 0)) AS INT64)))
FROM cur c CROSS JOIN agg a;

-- Volume (didn't shrink): raw.inquiries
INSERT INTO `your-project.data_quality.dq_results`
WITH cur AS (SELECT row_count AS v FROM `your-project.raw.__TABLES__` WHERE table_id = 'inquiries'),
prev AS (
  SELECT ARRAY_AGG(value_found ORDER BY run_ts DESC LIMIT 1)[SAFE_OFFSET(0)] AS pv
  FROM `your-project.data_quality.dq_results`
  WHERE check_type = 'volume_shrink' AND table_name = 'raw.inquiries' AND run_date < CURRENT_DATE()
)
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'volume_shrink', "Volume: didn't shrink", 'raw.inquiries', '',
  CASE WHEN p.pv IS NULL THEN 'BASELINE' WHEN c.v < p.pv * (1 - 1 / 100) THEN 'FAIL' ELSE 'PASS' END,
  c.v, 'No drop over 1%', IF(p.pv IS NULL, 'First run', FORMAT('Last run: %d rows', CAST(p.pv AS INT64)))
FROM cur c CROSS JOIN prev p;

-- Duplicates: raw.inquiries
INSERT INTO `your-project.data_quality.dq_results`
WITH r AS (
  SELECT IFNULL(SUM(c - 1), 0) AS v
  FROM (SELECT COUNT(*) AS c FROM `your-project.raw.inquiries` GROUP BY inquiry_id HAVING COUNT(*) > 1)
),
prev AS (
  SELECT ARRAY_AGG(value_found ORDER BY run_ts DESC LIMIT 1)[SAFE_OFFSET(0)] AS pv
  FROM `your-project.data_quality.dq_results`
  WHERE check_type = 'duplicates' AND table_name = 'raw.inquiries' AND run_date < CURRENT_DATE()
)
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'duplicates', 'No new duplicates', 'raw.inquiries', '',
  CASE WHEN r.v = 0 THEN 'PASS' WHEN p.pv IS NULL THEN 'BASELINE' WHEN r.v > p.pv THEN 'FAIL' ELSE 'PASS' END,
  r.v, "Duplicate rows on the key don't increase", 'Key: inquiry_id'
FROM r CROSS JOIN prev p;

-- Completeness: raw.inquiries
INSERT INTO `your-project.data_quality.dq_results`
WITH r AS (
  SELECT 100 * SAFE_DIVIDE(COUNTIF(IFNULL(TRIM(CAST(contact_id AS STRING)), '') = ''), COUNT(*)) AS blank_contact_id,
         100 * SAFE_DIVIDE(COUNTIF(IFNULL(TRIM(CAST(created_at AS STRING)), '') = ''), COUNT(*)) AS blank_created_at,
         100 * SAFE_DIVIDE(COUNTIF(IFNULL(TRIM(CAST(source AS STRING)), '') = ''), COUNT(*)) AS blank_source
  FROM `your-project.raw.inquiries`
)
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'completeness', 'Required fields filled in', 'raw.inquiries', '',
  IF(GREATEST(blank_contact_id, blank_created_at, blank_source) <= 5, 'PASS', 'FAIL'), ROUND(GREATEST(blank_contact_id, blank_created_at, blank_source), 2),
  'At most 5% blank', CONCAT(FORMAT('contact_id %.1f%%', blank_contact_id), ', ', FORMAT('created_at %.1f%%', blank_created_at), ', ', FORMAT('source %.1f%%', blank_source))
FROM r;

-- Dates make sense: raw.inquiries
INSERT INTO `your-project.data_quality.dq_results`
WITH r AS (
  SELECT COUNTIF((DATE(created_at) < DATE '2019-01-01' OR DATE(created_at) > CURRENT_DATE())) AS v FROM `your-project.raw.inquiries`
),
prev AS (
  SELECT ARRAY_AGG(value_found ORDER BY run_ts DESC LIMIT 1)[SAFE_OFFSET(0)] AS pv
  FROM `your-project.data_quality.dq_results`
  WHERE check_type = 'date_range' AND table_name = 'raw.inquiries' AND run_date < CURRENT_DATE()
)
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'date_range', 'Dates make sense', 'raw.inquiries', '',
  CASE WHEN r.v = 0 THEN 'PASS' WHEN p.pv IS NULL THEN 'BASELINE' WHEN r.v > p.pv THEN 'FAIL' ELSE 'PASS' END,
  r.v, 'No new dates out of range', 'Fields: created_at'
FROM r CROSS JOIN prev p;

-- Values on the approved list: raw.inquiries
INSERT INTO `your-project.data_quality.dq_results`
WITH cur AS (
  SELECT DISTINCT 'source' AS field, IFNULL(CAST(source AS STRING), '(blank)') AS value FROM `your-project.raw.inquiries`
  UNION ALL
  SELECT DISTINCT 'channel' AS field, IFNULL(CAST(channel AS STRING), '(blank)') AS value FROM `your-project.raw.inquiries`
),
new_vals AS (
  SELECT c.field, c.value FROM cur c
  LEFT JOIN `your-project.data_quality.dq_allowed_values` a ON a.table_name = 'raw.inquiries' AND a.field = c.field AND a.value = c.value
  WHERE a.value IS NULL
)
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'allowed_values', 'Values on the approved list', 'raw.inquiries', '',
  IF(COUNT(*) = 0, 'PASS', 'FAIL'), COUNT(*), 'No unapproved values',
  IF(COUNT(*) = 0, 'No new values', CONCAT('New: ', STRING_AGG(CONCAT(field, ' = ', value), '; ' LIMIT 5)))
FROM new_vals;

-- Freshness: raw.events
INSERT INTO `your-project.data_quality.dq_results`
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'freshness', 'Refreshed on time', 'raw.events', '',
  IF(h <= 23, 'PASS', 'FAIL'), h, '<= 23 hours',
  CONCAT('Last refreshed ', FORMAT_TIMESTAMP('%b %d %I:%M %p', lm))
FROM (
  SELECT TIMESTAMP_MILLIS(last_modified_time) AS lm,
         TIMESTAMP_DIFF(CURRENT_TIMESTAMP(), TIMESTAMP_MILLIS(last_modified_time), HOUR) AS h
  FROM `your-project.raw.__TABLES__` WHERE table_id = 'events'
);

-- Volume (normal growth): raw.events
INSERT INTO `your-project.data_quality.dq_results`
WITH cur AS (SELECT row_count AS v FROM `your-project.raw.__TABLES__` WHERE table_id = 'events'),
hist AS (
  SELECT value_found AS v, ROW_NUMBER() OVER (ORDER BY run_ts DESC) AS rn
  FROM `your-project.data_quality.dq_results` WHERE check_type = 'volume_growth' AND table_name = 'raw.events' AND run_date < CURRENT_DATE()
),
agg AS (
  SELECT MAX(IF(rn = 1, v, NULL)) AS v1,
         COUNT(*) AS n_prev,
         COUNTIF(rn <= 3) AS n_flat_window,
         COUNT(DISTINCT IF(rn <= 3, v, NULL)) AS distinct_recent,
         AVG(ABS(chg)) AS avg_chg
  FROM (SELECT v, rn, v - LEAD(v) OVER (ORDER BY rn) AS chg FROM hist WHERE rn <= 8)
)
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'volume_growth', 'Volume: normal growth', 'raw.events', '',
  CASE WHEN a.n_prev < 3 THEN 'BASELINE'
       WHEN a.distinct_recent = 1 AND c.v = a.v1 THEN 'FAIL'
       WHEN a.avg_chg > 0 AND ABS(c.v - a.v1) > 3 * a.avg_chg THEN 'FAIL'
       ELSE 'PASS' END,
  c.v, 'Moves within 3 runs; change under 3x usual',
  IF(a.n_prev < 3, 'Building history',
     FORMAT('Change vs last run: %+d; usual change about %d', CAST(c.v - a.v1 AS INT64), CAST(ROUND(IFNULL(a.avg_chg, 0)) AS INT64)))
FROM cur c CROSS JOIN agg a;

-- Volume (didn't shrink): raw.events
INSERT INTO `your-project.data_quality.dq_results`
WITH cur AS (SELECT row_count AS v FROM `your-project.raw.__TABLES__` WHERE table_id = 'events'),
prev AS (
  SELECT ARRAY_AGG(value_found ORDER BY run_ts DESC LIMIT 1)[SAFE_OFFSET(0)] AS pv
  FROM `your-project.data_quality.dq_results`
  WHERE check_type = 'volume_shrink' AND table_name = 'raw.events' AND run_date < CURRENT_DATE()
)
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'volume_shrink', "Volume: didn't shrink", 'raw.events', '',
  CASE WHEN p.pv IS NULL THEN 'BASELINE' WHEN c.v < p.pv * (1 - 1 / 100) THEN 'FAIL' ELSE 'PASS' END,
  c.v, 'No drop over 1%', IF(p.pv IS NULL, 'First run', FORMAT('Last run: %d rows', CAST(p.pv AS INT64)))
FROM cur c CROSS JOIN prev p;

-- Duplicates: raw.events
INSERT INTO `your-project.data_quality.dq_results`
WITH r AS (
  SELECT IFNULL(SUM(c - 1), 0) AS v
  FROM (SELECT COUNT(*) AS c FROM `your-project.raw.events` GROUP BY contact_id, event_name, event_date, event_time HAVING COUNT(*) > 1)
),
prev AS (
  SELECT ARRAY_AGG(value_found ORDER BY run_ts DESC LIMIT 1)[SAFE_OFFSET(0)] AS pv
  FROM `your-project.data_quality.dq_results`
  WHERE check_type = 'duplicates' AND table_name = 'raw.events' AND run_date < CURRENT_DATE()
)
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'duplicates', 'No new duplicates', 'raw.events', '',
  CASE WHEN r.v = 0 THEN 'PASS' WHEN p.pv IS NULL THEN 'BASELINE' WHEN r.v > p.pv THEN 'FAIL' ELSE 'PASS' END,
  r.v, "Duplicate rows on the key don't increase", 'Key: contact_id + event_name + event_date + event_time'
FROM r CROSS JOIN prev p;

-- Completeness: raw.events
INSERT INTO `your-project.data_quality.dq_results`
WITH r AS (
  SELECT 100 * SAFE_DIVIDE(COUNTIF(IFNULL(TRIM(CAST(contact_id AS STRING)), '') = ''), COUNT(*)) AS blank_contact_id,
         100 * SAFE_DIVIDE(COUNTIF(IFNULL(TRIM(CAST(event_name AS STRING)), '') = ''), COUNT(*)) AS blank_event_name,
         100 * SAFE_DIVIDE(COUNTIF(IFNULL(TRIM(CAST(event_date AS STRING)), '') = ''), COUNT(*)) AS blank_event_date
  FROM `your-project.raw.events`
)
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'completeness', 'Required fields filled in', 'raw.events', '',
  IF(GREATEST(blank_contact_id, blank_event_name, blank_event_date) <= 5, 'PASS', 'FAIL'), ROUND(GREATEST(blank_contact_id, blank_event_name, blank_event_date), 2),
  'At most 5% blank', CONCAT(FORMAT('contact_id %.1f%%', blank_contact_id), ', ', FORMAT('event_name %.1f%%', blank_event_name), ', ', FORMAT('event_date %.1f%%', blank_event_date))
FROM r;

-- Dates make sense: raw.events
INSERT INTO `your-project.data_quality.dq_results`
WITH r AS (
  SELECT COUNTIF((DATE(registered_at) < DATE '2019-01-01' OR DATE(registered_at) > CURRENT_DATE())
         OR (DATE(event_date) < DATE '2019-01-01' OR DATE(event_date) > DATE_ADD(CURRENT_DATE(), INTERVAL 365 DAY))) AS v FROM `your-project.raw.events`
),
prev AS (
  SELECT ARRAY_AGG(value_found ORDER BY run_ts DESC LIMIT 1)[SAFE_OFFSET(0)] AS pv
  FROM `your-project.data_quality.dq_results`
  WHERE check_type = 'date_range' AND table_name = 'raw.events' AND run_date < CURRENT_DATE()
)
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'date_range', 'Dates make sense', 'raw.events', '',
  CASE WHEN r.v = 0 THEN 'PASS' WHEN p.pv IS NULL THEN 'BASELINE' WHEN r.v > p.pv THEN 'FAIL' ELSE 'PASS' END,
  r.v, 'No new dates out of range', 'Fields: registered_at, event_date'
FROM r CROSS JOIN prev p;

-- Values on the approved list: raw.events
INSERT INTO `your-project.data_quality.dq_results`
WITH cur AS (
  SELECT DISTINCT 'event_type' AS field, IFNULL(CAST(event_type AS STRING), '(blank)') AS value FROM `your-project.raw.events`
),
new_vals AS (
  SELECT c.field, c.value FROM cur c
  LEFT JOIN `your-project.data_quality.dq_allowed_values` a ON a.table_name = 'raw.events' AND a.field = c.field AND a.value = c.value
  WHERE a.value IS NULL
)
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'allowed_values', 'Values on the approved list', 'raw.events', '',
  IF(COUNT(*) = 0, 'PASS', 'FAIL'), COUNT(*), 'No unapproved values',
  IF(COUNT(*) = 0, 'No new values', CONCAT('New: ', STRING_AGG(CONCAT(field, ' = ', value), '; ' LIMIT 5)))
FROM new_vals;

-- Unclassified share stays normal: raw.events
INSERT INTO `your-project.data_quality.dq_results`
WITH cur AS (
  SELECT 100 * SAFE_DIVIDE(COUNT(DISTINCT IF(IFNULL(TRIM(CAST(event_type AS STRING)), '') = '', CONCAT(CAST(event_name AS STRING), '|', CAST(event_date AS STRING)), NULL)),
                           COUNT(DISTINCT CONCAT(CAST(event_name AS STRING), '|', CAST(event_date AS STRING)))) AS v
  FROM `your-project.raw.events`
  WHERE DATE(event_date) >= DATE_SUB(CURRENT_DATE(), INTERVAL 365 DAY)
),
hist AS (
  SELECT AVG(value_found) AS avg_v, COUNT(*) AS n
  FROM (SELECT value_found FROM `your-project.data_quality.dq_results`
        WHERE check_type = 'category_drift' AND table_name = 'raw.events' AND run_date < CURRENT_DATE()
        ORDER BY run_ts DESC LIMIT 7)
)
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'category_drift', 'Unclassified share stays normal', 'raw.events', '',
  CASE WHEN h.n < 3 THEN 'BASELINE' WHEN c.v > 2 * h.avg_v AND c.v > 1 THEN 'FAIL' ELSE 'PASS' END,
  ROUND(c.v, 2), 'Under 2x the 7-run average', FORMAT('%.1f%% have no event_type', c.v)
FROM cur c CROSS JOIN hist h;

-- Freshness: raw.applications_degree
INSERT INTO `your-project.data_quality.dq_results`
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'freshness', 'Refreshed on time', 'raw.applications_degree', '',
  IF(h <= 23, 'PASS', 'FAIL'), h, '<= 23 hours',
  CONCAT('Last refreshed ', FORMAT_TIMESTAMP('%b %d %I:%M %p', lm))
FROM (
  SELECT TIMESTAMP_MILLIS(last_modified_time) AS lm,
         TIMESTAMP_DIFF(CURRENT_TIMESTAMP(), TIMESTAMP_MILLIS(last_modified_time), HOUR) AS h
  FROM `your-project.raw.__TABLES__` WHERE table_id = 'applications_degree'
);

-- Volume (normal growth): raw.applications_degree
INSERT INTO `your-project.data_quality.dq_results`
WITH cur AS (SELECT row_count AS v FROM `your-project.raw.__TABLES__` WHERE table_id = 'applications_degree'),
hist AS (
  SELECT value_found AS v, ROW_NUMBER() OVER (ORDER BY run_ts DESC) AS rn
  FROM `your-project.data_quality.dq_results` WHERE check_type = 'volume_growth' AND table_name = 'raw.applications_degree' AND run_date < CURRENT_DATE()
),
agg AS (
  SELECT MAX(IF(rn = 1, v, NULL)) AS v1,
         COUNT(*) AS n_prev,
         COUNTIF(rn <= 3) AS n_flat_window,
         COUNT(DISTINCT IF(rn <= 3, v, NULL)) AS distinct_recent,
         AVG(ABS(chg)) AS avg_chg
  FROM (SELECT v, rn, v - LEAD(v) OVER (ORDER BY rn) AS chg FROM hist WHERE rn <= 8)
)
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'volume_growth', 'Volume: normal growth', 'raw.applications_degree', '',
  CASE WHEN a.n_prev < 3 THEN 'BASELINE'
       WHEN a.distinct_recent = 1 AND c.v = a.v1 THEN 'FAIL'
       WHEN a.avg_chg > 0 AND ABS(c.v - a.v1) > 3 * a.avg_chg THEN 'FAIL'
       ELSE 'PASS' END,
  c.v, 'Moves within 3 runs; change under 3x usual',
  IF(a.n_prev < 3, 'Building history',
     FORMAT('Change vs last run: %+d; usual change about %d', CAST(c.v - a.v1 AS INT64), CAST(ROUND(IFNULL(a.avg_chg, 0)) AS INT64)))
FROM cur c CROSS JOIN agg a;

-- Volume (didn't shrink): raw.applications_degree
INSERT INTO `your-project.data_quality.dq_results`
WITH cur AS (SELECT row_count AS v FROM `your-project.raw.__TABLES__` WHERE table_id = 'applications_degree'),
prev AS (
  SELECT ARRAY_AGG(value_found ORDER BY run_ts DESC LIMIT 1)[SAFE_OFFSET(0)] AS pv
  FROM `your-project.data_quality.dq_results`
  WHERE check_type = 'volume_shrink' AND table_name = 'raw.applications_degree' AND run_date < CURRENT_DATE()
)
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'volume_shrink', "Volume: didn't shrink", 'raw.applications_degree', '',
  CASE WHEN p.pv IS NULL THEN 'BASELINE' WHEN c.v < p.pv * (1 - 1 / 100) THEN 'FAIL' ELSE 'PASS' END,
  c.v, 'No drop over 1%', IF(p.pv IS NULL, 'First run', FORMAT('Last run: %d rows', CAST(p.pv AS INT64)))
FROM cur c CROSS JOIN prev p;

-- Duplicates: raw.applications_degree
INSERT INTO `your-project.data_quality.dq_results`
WITH r AS (
  SELECT IFNULL(SUM(c - 1), 0) AS v
  FROM (SELECT COUNT(*) AS c FROM `your-project.raw.applications_degree` GROUP BY application_id HAVING COUNT(*) > 1)
),
prev AS (
  SELECT ARRAY_AGG(value_found ORDER BY run_ts DESC LIMIT 1)[SAFE_OFFSET(0)] AS pv
  FROM `your-project.data_quality.dq_results`
  WHERE check_type = 'duplicates' AND table_name = 'raw.applications_degree' AND run_date < CURRENT_DATE()
)
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'duplicates', 'No new duplicates', 'raw.applications_degree', '',
  CASE WHEN r.v = 0 THEN 'PASS' WHEN p.pv IS NULL THEN 'BASELINE' WHEN r.v > p.pv THEN 'FAIL' ELSE 'PASS' END,
  r.v, "Duplicate rows on the key don't increase", 'Key: application_id'
FROM r CROSS JOIN prev p;

-- Completeness: raw.applications_degree
INSERT INTO `your-project.data_quality.dq_results`
WITH r AS (
  SELECT 100 * SAFE_DIVIDE(COUNTIF(IFNULL(TRIM(CAST(contact_id AS STRING)), '') = ''), COUNT(*)) AS blank_contact_id,
         100 * SAFE_DIVIDE(COUNTIF(IFNULL(TRIM(CAST(program AS STRING)), '') = ''), COUNT(*)) AS blank_program,
         100 * SAFE_DIVIDE(COUNTIF(IFNULL(TRIM(CAST(started_at AS STRING)), '') = ''), COUNT(*)) AS blank_started_at
  FROM `your-project.raw.applications_degree`
)
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'completeness', 'Required fields filled in', 'raw.applications_degree', '',
  IF(GREATEST(blank_contact_id, blank_program, blank_started_at) <= 5, 'PASS', 'FAIL'), ROUND(GREATEST(blank_contact_id, blank_program, blank_started_at), 2),
  'At most 5% blank', CONCAT(FORMAT('contact_id %.1f%%', blank_contact_id), ', ', FORMAT('program %.1f%%', blank_program), ', ', FORMAT('started_at %.1f%%', blank_started_at))
FROM r;

-- Freshness: raw.applications_course
INSERT INTO `your-project.data_quality.dq_results`
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'freshness', 'Refreshed on time', 'raw.applications_course', '',
  IF(h <= 23, 'PASS', 'FAIL'), h, '<= 23 hours',
  CONCAT('Last refreshed ', FORMAT_TIMESTAMP('%b %d %I:%M %p', lm))
FROM (
  SELECT TIMESTAMP_MILLIS(last_modified_time) AS lm,
         TIMESTAMP_DIFF(CURRENT_TIMESTAMP(), TIMESTAMP_MILLIS(last_modified_time), HOUR) AS h
  FROM `your-project.raw.__TABLES__` WHERE table_id = 'applications_course'
);

-- Volume (normal growth): raw.applications_course
INSERT INTO `your-project.data_quality.dq_results`
WITH cur AS (SELECT row_count AS v FROM `your-project.raw.__TABLES__` WHERE table_id = 'applications_course'),
hist AS (
  SELECT value_found AS v, ROW_NUMBER() OVER (ORDER BY run_ts DESC) AS rn
  FROM `your-project.data_quality.dq_results` WHERE check_type = 'volume_growth' AND table_name = 'raw.applications_course' AND run_date < CURRENT_DATE()
),
agg AS (
  SELECT MAX(IF(rn = 1, v, NULL)) AS v1,
         COUNT(*) AS n_prev,
         COUNTIF(rn <= 3) AS n_flat_window,
         COUNT(DISTINCT IF(rn <= 3, v, NULL)) AS distinct_recent,
         AVG(ABS(chg)) AS avg_chg
  FROM (SELECT v, rn, v - LEAD(v) OVER (ORDER BY rn) AS chg FROM hist WHERE rn <= 8)
)
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'volume_growth', 'Volume: normal growth', 'raw.applications_course', '',
  CASE WHEN a.n_prev < 3 THEN 'BASELINE'
       WHEN a.distinct_recent = 1 AND c.v = a.v1 THEN 'FAIL'
       WHEN a.avg_chg > 0 AND ABS(c.v - a.v1) > 3 * a.avg_chg THEN 'FAIL'
       ELSE 'PASS' END,
  c.v, 'Moves within 3 runs; change under 3x usual',
  IF(a.n_prev < 3, 'Building history',
     FORMAT('Change vs last run: %+d; usual change about %d', CAST(c.v - a.v1 AS INT64), CAST(ROUND(IFNULL(a.avg_chg, 0)) AS INT64)))
FROM cur c CROSS JOIN agg a;

-- Volume (didn't shrink): raw.applications_course
INSERT INTO `your-project.data_quality.dq_results`
WITH cur AS (SELECT row_count AS v FROM `your-project.raw.__TABLES__` WHERE table_id = 'applications_course'),
prev AS (
  SELECT ARRAY_AGG(value_found ORDER BY run_ts DESC LIMIT 1)[SAFE_OFFSET(0)] AS pv
  FROM `your-project.data_quality.dq_results`
  WHERE check_type = 'volume_shrink' AND table_name = 'raw.applications_course' AND run_date < CURRENT_DATE()
)
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'volume_shrink', "Volume: didn't shrink", 'raw.applications_course', '',
  CASE WHEN p.pv IS NULL THEN 'BASELINE' WHEN c.v < p.pv * (1 - 1 / 100) THEN 'FAIL' ELSE 'PASS' END,
  c.v, 'No drop over 1%', IF(p.pv IS NULL, 'First run', FORMAT('Last run: %d rows', CAST(p.pv AS INT64)))
FROM cur c CROSS JOIN prev p;

-- Duplicates: raw.applications_course
INSERT INTO `your-project.data_quality.dq_results`
WITH r AS (
  SELECT IFNULL(SUM(c - 1), 0) AS v
  FROM (SELECT COUNT(*) AS c FROM `your-project.raw.applications_course` GROUP BY application_id HAVING COUNT(*) > 1)
),
prev AS (
  SELECT ARRAY_AGG(value_found ORDER BY run_ts DESC LIMIT 1)[SAFE_OFFSET(0)] AS pv
  FROM `your-project.data_quality.dq_results`
  WHERE check_type = 'duplicates' AND table_name = 'raw.applications_course' AND run_date < CURRENT_DATE()
)
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'duplicates', 'No new duplicates', 'raw.applications_course', '',
  CASE WHEN r.v = 0 THEN 'PASS' WHEN p.pv IS NULL THEN 'BASELINE' WHEN r.v > p.pv THEN 'FAIL' ELSE 'PASS' END,
  r.v, "Duplicate rows on the key don't increase", 'Key: application_id'
FROM r CROSS JOIN prev p;

-- Completeness: raw.applications_course
INSERT INTO `your-project.data_quality.dq_results`
WITH r AS (
  SELECT 100 * SAFE_DIVIDE(COUNTIF(IFNULL(TRIM(CAST(contact_id AS STRING)), '') = ''), COUNT(*)) AS blank_contact_id,
         100 * SAFE_DIVIDE(COUNTIF(IFNULL(TRIM(CAST(program AS STRING)), '') = ''), COUNT(*)) AS blank_program,
         100 * SAFE_DIVIDE(COUNTIF(IFNULL(TRIM(CAST(started_at AS STRING)), '') = ''), COUNT(*)) AS blank_started_at
  FROM `your-project.raw.applications_course`
)
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'completeness', 'Required fields filled in', 'raw.applications_course', '',
  IF(GREATEST(blank_contact_id, blank_program, blank_started_at) <= 5, 'PASS', 'FAIL'), ROUND(GREATEST(blank_contact_id, blank_program, blank_started_at), 2),
  'At most 5% blank', CONCAT(FORMAT('contact_id %.1f%%', blank_contact_id), ', ', FORMAT('program %.1f%%', blank_program), ', ', FORMAT('started_at %.1f%%', blank_started_at))
FROM r;

-- Freshness: reporting.applications
INSERT INTO `your-project.data_quality.dq_results`
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'freshness', 'Refreshed on time', 'reporting.applications', '',
  IF(h <= 23, 'PASS', 'FAIL'), h, '<= 23 hours',
  CONCAT('Last refreshed ', FORMAT_TIMESTAMP('%b %d %I:%M %p', lm))
FROM (
  SELECT TIMESTAMP_MILLIS(last_modified_time) AS lm,
         TIMESTAMP_DIFF(CURRENT_TIMESTAMP(), TIMESTAMP_MILLIS(last_modified_time), HOUR) AS h
  FROM `your-project.reporting.__TABLES__` WHERE table_id = 'applications'
);

-- Volume (normal growth): reporting.applications
INSERT INTO `your-project.data_quality.dq_results`
WITH cur AS (SELECT row_count AS v FROM `your-project.reporting.__TABLES__` WHERE table_id = 'applications'),
hist AS (
  SELECT value_found AS v, ROW_NUMBER() OVER (ORDER BY run_ts DESC) AS rn
  FROM `your-project.data_quality.dq_results` WHERE check_type = 'volume_growth' AND table_name = 'reporting.applications' AND run_date < CURRENT_DATE()
),
agg AS (
  SELECT MAX(IF(rn = 1, v, NULL)) AS v1,
         COUNT(*) AS n_prev,
         COUNTIF(rn <= 3) AS n_flat_window,
         COUNT(DISTINCT IF(rn <= 3, v, NULL)) AS distinct_recent,
         AVG(ABS(chg)) AS avg_chg
  FROM (SELECT v, rn, v - LEAD(v) OVER (ORDER BY rn) AS chg FROM hist WHERE rn <= 8)
)
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'volume_growth', 'Volume: normal growth', 'reporting.applications', '',
  CASE WHEN a.n_prev < 3 THEN 'BASELINE'
       WHEN a.distinct_recent = 1 AND c.v = a.v1 THEN 'FAIL'
       WHEN a.avg_chg > 0 AND ABS(c.v - a.v1) > 3 * a.avg_chg THEN 'FAIL'
       ELSE 'PASS' END,
  c.v, 'Moves within 3 runs; change under 3x usual',
  IF(a.n_prev < 3, 'Building history',
     FORMAT('Change vs last run: %+d; usual change about %d', CAST(c.v - a.v1 AS INT64), CAST(ROUND(IFNULL(a.avg_chg, 0)) AS INT64)))
FROM cur c CROSS JOIN agg a;

-- Volume (didn't shrink): reporting.applications
INSERT INTO `your-project.data_quality.dq_results`
WITH cur AS (SELECT row_count AS v FROM `your-project.reporting.__TABLES__` WHERE table_id = 'applications'),
prev AS (
  SELECT ARRAY_AGG(value_found ORDER BY run_ts DESC LIMIT 1)[SAFE_OFFSET(0)] AS pv
  FROM `your-project.data_quality.dq_results`
  WHERE check_type = 'volume_shrink' AND table_name = 'reporting.applications' AND run_date < CURRENT_DATE()
)
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'volume_shrink', "Volume: didn't shrink", 'reporting.applications', '',
  CASE WHEN p.pv IS NULL THEN 'BASELINE' WHEN c.v < p.pv * (1 - 1 / 100) THEN 'FAIL' ELSE 'PASS' END,
  c.v, 'No drop over 1%', IF(p.pv IS NULL, 'First run', FORMAT('Last run: %d rows', CAST(p.pv AS INT64)))
FROM cur c CROSS JOIN prev p;

-- Parts add up: reporting.applications
INSERT INTO `your-project.data_quality.dq_results`
WITH r AS (
  SELECT (SELECT COUNT(*) FROM `your-project.reporting.applications`) AS v,
         (SELECT COUNT(*) FROM `your-project.raw.applications_degree`) + (SELECT COUNT(*) FROM `your-project.raw.applications_course`) AS expected
)
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'reconciliation', 'Parts add up', 'reporting.applications', '',
  IF(v = expected, 'PASS', 'FAIL'), v, FORMAT('= %d (sum of parts)', expected), 'raw.applications_degree + raw.applications_course'
FROM r;

-- Dates make sense: reporting.applications
INSERT INTO `your-project.data_quality.dq_results`
WITH r AS (
  SELECT COUNTIF((DATE(started_at) < DATE '2019-01-01' OR DATE(started_at) > CURRENT_DATE())
         OR (DATE(submitted_at) < DATE '2019-01-01' OR DATE(submitted_at) > CURRENT_DATE())
         OR (DATE(decided_at) < DATE '2019-01-01' OR DATE(decided_at) > CURRENT_DATE())) AS v FROM `your-project.reporting.applications`
),
prev AS (
  SELECT ARRAY_AGG(value_found ORDER BY run_ts DESC LIMIT 1)[SAFE_OFFSET(0)] AS pv
  FROM `your-project.data_quality.dq_results`
  WHERE check_type = 'date_range' AND table_name = 'reporting.applications' AND run_date < CURRENT_DATE()
)
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'date_range', 'Dates make sense', 'reporting.applications', '',
  CASE WHEN r.v = 0 THEN 'PASS' WHEN p.pv IS NULL THEN 'BASELINE' WHEN r.v > p.pv THEN 'FAIL' ELSE 'PASS' END,
  r.v, 'No new dates out of range', 'Fields: started_at, submitted_at, decided_at'
FROM r CROSS JOIN prev p;

-- Dates in the right order: reporting.applications
INSERT INTO `your-project.data_quality.dq_results`
WITH r AS (SELECT COUNTIF(submitted_at < started_at OR decided_at < submitted_at) AS v FROM `your-project.reporting.applications`),
prev AS (
  SELECT ARRAY_AGG(value_found ORDER BY run_ts DESC LIMIT 1)[SAFE_OFFSET(0)] AS pv
  FROM `your-project.data_quality.dq_results`
  WHERE check_type = 'date_order' AND table_name = 'reporting.applications' AND run_date < CURRENT_DATE()
)
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'date_order', 'Dates in the right order', 'reporting.applications', '',
  CASE WHEN r.v = 0 THEN 'PASS' WHEN p.pv IS NULL THEN 'BASELINE' WHEN r.v > p.pv THEN 'FAIL' ELSE 'PASS' END,
  r.v, 'No new out-of-order dates', 'started_at <= submitted_at <= decided_at'
FROM r CROSS JOIN prev p;

-- Funnel steps in order: reporting.applications
INSERT INTO `your-project.data_quality.dq_results`
WITH r AS (SELECT COUNTIF(submitted_at IS NULL AND (IFNULL(TRIM(CAST(decision AS STRING)), '') NOT IN ('', 'Pending') OR IFNULL(TRIM(CAST(start_term AS STRING)), '') NOT IN ('', 'Pending'))) AS v FROM `your-project.reporting.applications`),
prev AS (
  SELECT ARRAY_AGG(value_found ORDER BY run_ts DESC LIMIT 1)[SAFE_OFFSET(0)] AS pv
  FROM `your-project.data_quality.dq_results`
  WHERE check_type = 'funnel_order' AND table_name = 'reporting.applications' AND run_date < CURRENT_DATE()
)
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'funnel_order', 'Funnel steps in order', 'reporting.applications', '',
  CASE WHEN r.v = 0 THEN 'PASS' WHEN p.pv IS NULL THEN 'BASELINE' WHEN r.v > p.pv THEN 'FAIL' ELSE 'PASS' END,
  r.v, 'No new skipped steps', 'decision, start_term present without submitted_at'
FROM r CROSS JOIN prev p;

-- Values on the approved list: reporting.applications
INSERT INTO `your-project.data_quality.dq_results`
WITH cur AS (
  SELECT DISTINCT 'program' AS field, IFNULL(CAST(program AS STRING), '(blank)') AS value FROM `your-project.reporting.applications`
),
new_vals AS (
  SELECT c.field, c.value FROM cur c
  LEFT JOIN `your-project.data_quality.dq_allowed_values` a ON a.table_name = 'reporting.applications' AND a.field = c.field AND a.value = c.value
  WHERE a.value IS NULL
)
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'allowed_values', 'Values on the approved list', 'reporting.applications', '',
  IF(COUNT(*) = 0, 'PASS', 'FAIL'), COUNT(*), 'No unapproved values',
  IF(COUNT(*) = 0, 'No new values', CONCAT('New: ', STRING_AGG(CONCAT(field, ' = ', value), '; ' LIMIT 5)))
FROM new_vals;

-- Freshness: analytics.contact_summary
INSERT INTO `your-project.data_quality.dq_results`
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'freshness', 'Refreshed on time', 'analytics.contact_summary', '',
  IF(h <= 23, 'PASS', 'FAIL'), h, '<= 23 hours',
  CONCAT('Last refreshed ', FORMAT_TIMESTAMP('%b %d %I:%M %p', lm))
FROM (
  SELECT TIMESTAMP_MILLIS(last_modified_time) AS lm,
         TIMESTAMP_DIFF(CURRENT_TIMESTAMP(), TIMESTAMP_MILLIS(last_modified_time), HOUR) AS h
  FROM `your-project.analytics.__TABLES__` WHERE table_id = 'contact_summary'
);

-- Volume (normal growth): analytics.contact_summary
INSERT INTO `your-project.data_quality.dq_results`
WITH cur AS (SELECT row_count AS v FROM `your-project.analytics.__TABLES__` WHERE table_id = 'contact_summary'),
hist AS (
  SELECT value_found AS v, ROW_NUMBER() OVER (ORDER BY run_ts DESC) AS rn
  FROM `your-project.data_quality.dq_results` WHERE check_type = 'volume_growth' AND table_name = 'analytics.contact_summary' AND run_date < CURRENT_DATE()
),
agg AS (
  SELECT MAX(IF(rn = 1, v, NULL)) AS v1,
         COUNT(*) AS n_prev,
         COUNTIF(rn <= 3) AS n_flat_window,
         COUNT(DISTINCT IF(rn <= 3, v, NULL)) AS distinct_recent,
         AVG(ABS(chg)) AS avg_chg
  FROM (SELECT v, rn, v - LEAD(v) OVER (ORDER BY rn) AS chg FROM hist WHERE rn <= 8)
)
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'volume_growth', 'Volume: normal growth', 'analytics.contact_summary', '',
  CASE WHEN a.n_prev < 3 THEN 'BASELINE'
       WHEN a.distinct_recent = 1 AND c.v = a.v1 THEN 'FAIL'
       WHEN a.avg_chg > 0 AND ABS(c.v - a.v1) > 3 * a.avg_chg THEN 'FAIL'
       ELSE 'PASS' END,
  c.v, 'Moves within 3 runs; change under 3x usual',
  IF(a.n_prev < 3, 'Building history',
     FORMAT('Change vs last run: %+d; usual change about %d', CAST(c.v - a.v1 AS INT64), CAST(ROUND(IFNULL(a.avg_chg, 0)) AS INT64)))
FROM cur c CROSS JOIN agg a;

-- Volume (didn't shrink): analytics.contact_summary
INSERT INTO `your-project.data_quality.dq_results`
WITH cur AS (SELECT row_count AS v FROM `your-project.analytics.__TABLES__` WHERE table_id = 'contact_summary'),
prev AS (
  SELECT ARRAY_AGG(value_found ORDER BY run_ts DESC LIMIT 1)[SAFE_OFFSET(0)] AS pv
  FROM `your-project.data_quality.dq_results`
  WHERE check_type = 'volume_shrink' AND table_name = 'analytics.contact_summary' AND run_date < CURRENT_DATE()
)
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'volume_shrink', "Volume: didn't shrink", 'analytics.contact_summary', '',
  CASE WHEN p.pv IS NULL THEN 'BASELINE' WHEN c.v < p.pv * (1 - 1 / 100) THEN 'FAIL' ELSE 'PASS' END,
  c.v, 'No drop over 1%', IF(p.pv IS NULL, 'First run', FORMAT('Last run: %d rows', CAST(p.pv AS INT64)))
FROM cur c CROSS JOIN prev p;

-- Joins still match: analytics.contact_summary
INSERT INTO `your-project.data_quality.dq_results`
WITH r AS (
  SELECT 100 * AVG(IF(IFNULL(inquiries, 0) > 0 OR IFNULL(events, 0) > 0, 1, 0)) AS v FROM `your-project.analytics.contact_summary`
),
prev AS (
  SELECT ARRAY_AGG(value_found ORDER BY run_ts DESC LIMIT 1)[SAFE_OFFSET(0)] AS pv
  FROM `your-project.data_quality.dq_results`
  WHERE check_type = 'join_coverage' AND table_name = 'analytics.contact_summary' AND run_date < CURRENT_DATE()
)
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'join_coverage', 'Joins still match', 'analytics.contact_summary', '',
  CASE WHEN p.pv IS NULL THEN 'BASELINE' WHEN r.v < p.pv * (1 - 20 / 100) THEN 'FAIL' ELSE 'PASS' END,
  ROUND(r.v, 2), 'Match rate not down over 20%', FORMAT('%.1f%% of rows linked to inquiries or events', r.v)
FROM r CROSS JOIN prev p;
