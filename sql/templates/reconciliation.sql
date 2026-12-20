-- Parts add up: {table}
INSERT INTO `{results}`
WITH r AS (
  SELECT (SELECT COUNT(*) FROM `{project}.{table}`) AS v,
         {parts_sum} AS expected
)
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'reconciliation', 'Parts add up', '{table}', '',
  IF(v = expected, 'PASS', 'FAIL'), v, FORMAT('= %d (sum of parts)', expected), '{parts_desc}'
FROM r;
