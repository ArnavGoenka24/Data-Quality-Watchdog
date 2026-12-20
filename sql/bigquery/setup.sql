-- =====================================================================
-- One-time setup (GENERATED from config/checks.yaml)
-- =====================================================================
CREATE SCHEMA IF NOT EXISTS `your-project.data_quality`;

-- The results log: one row per check, per table, per day
CREATE TABLE IF NOT EXISTS `your-project.data_quality.dq_results` (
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
CREATE TABLE IF NOT EXISTS `your-project.data_quality.dq_allowed_values` (table_name STRING, field STRING, value STRING);
INSERT INTO `your-project.data_quality.dq_allowed_values` (table_name, field, value)
SELECT DISTINCT 'raw.inquiries', 'source', IFNULL(CAST(source AS STRING), '(blank)') FROM `your-project.raw.inquiries`
UNION DISTINCT
SELECT DISTINCT 'raw.inquiries', 'channel', IFNULL(CAST(channel AS STRING), '(blank)') FROM `your-project.raw.inquiries`
UNION DISTINCT
SELECT DISTINCT 'raw.events', 'event_type', IFNULL(CAST(event_type AS STRING), '(blank)') FROM `your-project.raw.events`
UNION DISTINCT
SELECT DISTINCT 'reporting.applications', 'program', IFNULL(CAST(program AS STRING), '(blank)') FROM `your-project.reporting.applications`;
