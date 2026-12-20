-- Freshness: {table}
INSERT INTO `{results}`
SELECT CURRENT_TIMESTAMP(), CURRENT_DATE(), 'freshness', 'Refreshed on time', '{table}', '',
  IF(h <= {hours}, 'PASS', 'FAIL'), h, '<= {hours} hours',
  CONCAT('Last refreshed ', FORMAT_TIMESTAMP('%b %d %I:%M %p', lm))
FROM (
  SELECT TIMESTAMP_MILLIS(last_modified_time) AS lm,
         TIMESTAMP_DIFF(CURRENT_TIMESTAMP(), TIMESTAMP_MILLIS(last_modified_time), HOUR) AS h
  FROM `{project}.{dataset}.__TABLES__` WHERE table_id = '{table_id}'
);
