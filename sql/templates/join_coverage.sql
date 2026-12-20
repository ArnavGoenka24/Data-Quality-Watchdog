-- Joins still match: {table}
INSERT INTO `{results}`
WITH r AS (
  SELECT 100 * AVG(IF({linked_condition}, 1, 0)) AS v FROM `{project}.{table}`
),
{prev}
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'join_coverage', 'Joins still match', '{table}', '',
  CASE WHEN p.pv IS NULL THEN 'BASELINE' WHEN r.v < p.pv * (1 - {drop} / 100) THEN 'FAIL' ELSE 'PASS' END,
  ROUND(r.v, 2), 'Match rate not down over {drop}%', FORMAT('%.1f%% of rows linked to {linked_desc}', r.v)
FROM r CROSS JOIN prev p;
