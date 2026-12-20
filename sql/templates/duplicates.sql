-- Duplicates: {table}
INSERT INTO `{results}`
WITH r AS (
  SELECT IFNULL(SUM(c - 1), 0) AS v
  FROM (SELECT COUNT(*) AS c FROM `{project}.{table}` GROUP BY {key_cols} HAVING COUNT(*) > 1)
),
{prev}
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'duplicates', 'No new duplicates', '{table}', '',
  CASE WHEN r.v = 0 THEN 'PASS' WHEN p.pv IS NULL THEN 'BASELINE' WHEN r.v > p.pv THEN 'FAIL' ELSE 'PASS' END,
  r.v, "Duplicate rows on the key don't increase", 'Key: {key_desc}'
FROM r CROSS JOIN prev p;
