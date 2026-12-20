-- Funnel steps in order: {table}
INSERT INTO `{results}`
WITH r AS (SELECT COUNTIF({requires} IS NULL AND ({later_conditions})) AS v FROM `{project}.{table}`),
{prev}
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'funnel_order', 'Funnel steps in order', '{table}', '',
  CASE WHEN r.v = 0 THEN 'PASS' WHEN p.pv IS NULL THEN 'BASELINE' WHEN r.v > p.pv THEN 'FAIL' ELSE 'PASS' END,
  r.v, 'No new skipped steps', '{then_desc} present without {requires}'
FROM r CROSS JOIN prev p;
