-- Volume (normal growth): {table}
INSERT INTO `{results}`
WITH cur AS (SELECT row_count AS v FROM `{project}.{dataset}.__TABLES__` WHERE table_id = '{table_id}'),
hist AS (
  SELECT value_found AS v, ROW_NUMBER() OVER (ORDER BY run_ts DESC) AS rn
  FROM `{results}` WHERE check_type = 'volume_growth' AND table_name = '{table}' AND run_date < CURRENT_DATE()
),
agg AS (
  SELECT MAX(IF(rn = 1, v, NULL)) AS v1,
         COUNT(*) AS n_prev,
         COUNTIF(rn <= {flat}) AS n_flat_window,
         COUNT(DISTINCT IF(rn <= {flat}, v, NULL)) AS distinct_recent,
         AVG(ABS(chg)) AS avg_chg
  FROM (SELECT v, rn, v - LEAD(v) OVER (ORDER BY rn) AS chg FROM hist WHERE rn <= 8)
)
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'volume_growth', 'Volume: normal growth', '{table}', '',
  CASE WHEN a.n_prev < {flat} THEN 'BASELINE'
       WHEN a.distinct_recent = 1 AND c.v = a.v1 THEN 'FAIL'
       WHEN a.avg_chg > 0 AND ABS(c.v - a.v1) > {spike} * a.avg_chg THEN 'FAIL'
       ELSE 'PASS' END,
  c.v, 'Moves within {flat} runs; change under {spike}x usual',
  IF(a.n_prev < {flat}, 'Building history',
     FORMAT('Change vs last run: %+d; usual change about %d', CAST(c.v - a.v1 AS INT64), CAST(ROUND(IFNULL(a.avg_chg, 0)) AS INT64)))
FROM cur c CROSS JOIN agg a;

-- Volume (didn't shrink): {table}
INSERT INTO `{results}`
WITH cur AS (SELECT row_count AS v FROM `{project}.{dataset}.__TABLES__` WHERE table_id = '{table_id}'),
{prev_shrink}
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'volume_shrink', "Volume: didn't shrink", '{table}', '',
  CASE WHEN p.pv IS NULL THEN 'BASELINE' WHEN c.v < p.pv * (1 - {tol} / 100) THEN 'FAIL' ELSE 'PASS' END,
  c.v, 'No drop over {tol}%', IF(p.pv IS NULL, 'First run', FORMAT('Last run: %d rows', CAST(p.pv AS INT64)))
FROM cur c CROSS JOIN prev p;
