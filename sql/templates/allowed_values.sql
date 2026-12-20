-- Values on the approved list: {table}
INSERT INTO `{results}`
WITH cur AS (
  {distinct_values}
),
new_vals AS (
  SELECT c.field, c.value FROM cur c
  LEFT JOIN `{allowed}` a ON a.table_name = '{table}' AND a.field = c.field AND a.value = c.value
  WHERE a.value IS NULL
)
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'allowed_values', 'Values on the approved list', '{table}', '',
  IF(COUNT(*) = 0, 'PASS', 'FAIL'), COUNT(*), 'No unapproved values',
  IF(COUNT(*) = 0, 'No new values', CONCAT('New: ', STRING_AGG(CONCAT(field, ' = ', value), '; ' LIMIT 5)))
FROM new_vals;
