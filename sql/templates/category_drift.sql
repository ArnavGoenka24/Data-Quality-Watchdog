-- Unclassified share stays normal: {table}
INSERT INTO `{results}`
WITH cur AS (
  SELECT 100 * SAFE_DIVIDE(COUNT(DISTINCT IF(IFNULL(TRIM(CAST({field} AS STRING)), '') = '', {item}, NULL)),
                           COUNT(DISTINCT {item})) AS v
  FROM `{project}.{table}`
  WHERE DATE({date_field}) >= DATE_SUB(CURRENT_DATE(), INTERVAL {window} DAY)
),
hist AS (
  SELECT AVG(value_found) AS avg_v, COUNT(*) AS n
  FROM (SELECT value_found FROM `{results}`
        WHERE check_type = 'category_drift' AND table_name = '{table}' AND run_date < CURRENT_DATE()
        ORDER BY run_ts DESC LIMIT 7)
)
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'category_drift', 'Unclassified share stays normal', '{table}', '',
  CASE WHEN h.n < 3 THEN 'BASELINE' WHEN c.v > {factor} * h.avg_v AND c.v > 1 THEN 'FAIL' ELSE 'PASS' END,
  ROUND(c.v, 2), 'Under {factor}x the 7-run average', FORMAT('%.1f%% have no {field}', c.v)
FROM cur c CROSS JOIN hist h;
