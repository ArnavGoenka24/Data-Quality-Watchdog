-- Dates in the right order: {table}
INSERT INTO `{results}`
WITH r AS (SELECT COUNTIF({order_conditions}) AS v FROM `{project}.{table}`),
{prev}
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'date_order', 'Dates in the right order', '{table}', '',
  CASE WHEN r.v = 0 THEN 'PASS' WHEN p.pv IS NULL THEN 'BASELINE' WHEN r.v > p.pv THEN 'FAIL' ELSE 'PASS' END,
  r.v, 'No new out-of-order dates', '{sequence_desc}'
FROM r CROSS JOIN prev p;
