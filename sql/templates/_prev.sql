prev AS (
  SELECT ARRAY_AGG(value_found ORDER BY run_ts DESC LIMIT 1)[SAFE_OFFSET(0)] AS pv
  FROM `{results}`
  WHERE check_type = '{check}' AND table_name = '{table}' AND run_date < CURRENT_DATE()
)
