-- Completeness: {table}
INSERT INTO `{results}`
WITH r AS (
  SELECT {blank_pcts}
  FROM `{project}.{table}`
)
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'completeness', 'Required fields filled in', '{table}', '',
  IF(GREATEST({blank_cols}) <= {limit}, 'PASS', 'FAIL'), ROUND(GREATEST({blank_cols}), 2),
  'At most {limit}% blank', CONCAT({blank_details})
FROM r;
