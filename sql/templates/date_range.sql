-- Dates make sense: {table}
INSERT INTO `{results}`
WITH r AS (
  SELECT COUNTIF({bad_date_conditions}) AS v FROM `{project}.{table}`
),
{prev}
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'date_range', 'Dates make sense', '{table}', '',
  CASE WHEN r.v = 0 THEN 'PASS' WHEN p.pv IS NULL THEN 'BASELINE' WHEN r.v > p.pv THEN 'FAIL' ELSE 'PASS' END,
  r.v, 'No new dates out of range', 'Fields: {date_fields}'
FROM r CROSS JOIN prev p;
