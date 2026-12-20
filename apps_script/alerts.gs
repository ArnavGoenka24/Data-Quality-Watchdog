/**
 * Data Quality Watchdog: email alerts (Google Apps Script)
 *
 * Two functions, each on its own time-driven trigger:
 *   weeklyDigest()       Mondays 9 AM: every FAIL from the last 7 days, with a short
 *                        plain-English explanation written by Gemini (BigQuery AI.GENERATE)
 *   dailyFailureAlert()  Daily, 1 hour after the checks run: emails only if today has a FAIL
 *
 * Setup: Extensions > Services > add "BigQuery API". Replace PROJECT_ID, the dataset
 * names and RECIPIENTS. The Gemini step needs a BigQuery connection to Vertex AI
 * (see README); without it, the digest still sends the table of failures.
 */
const PROJECT_ID = 'your-project';
const DQ_TABLE = 'your-project.data_quality.dq_results';
const AI_CONNECTION = 'your-project.us.vertex-ai';   // BigQuery connection to Vertex AI
const RECIPIENTS = 'you@example.com';
const DASHBOARD_URL = 'https://lookerstudio.google.com/your-dashboard';

function runQuery_(sql) {
  const res = BigQuery.Jobs.query({ query: sql, useLegacySql: false, timeoutMs: 120000 }, PROJECT_ID);
  const fields = (res.schema && res.schema.fields || []).map(f => f.name);
  return (res.rows || []).map(r => Object.fromEntries(r.f.map((c, i) => [fields[i], c.v])));
}

function htmlTable_(rows, cols) {
  const th = cols.map(c => `<th style="background:#257de0;color:#fff;padding:6px;text-align:left">${c}</th>`).join('');
  const tr = rows.map(r => '<tr>' + cols.map(c => `<td style="padding:6px;border-bottom:1px solid #ddd">${r[c] ?? ''}</td>`).join('') + '</tr>').join('');
  return `<table style="border-collapse:collapse;font-family:Arial;font-size:12px">${'<tr>' + th + '</tr>' + tr}</table>`;
}

/** Monday digest: last 7 days of failures + Gemini explanation per failure. */
function weeklyDigest() {
  const fails = runQuery_(`
    SELECT run_date, check_type, check_name, table_name, value_found, threshold, IFNULL(details, '') AS details
    FROM \`${DQ_TABLE}\`
    WHERE result = 'FAIL' AND run_date >= DATE_SUB(CURRENT_DATE(), INTERVAL 7 DAY)
    ORDER BY run_date, table_name`);

  const runs = runQuery_(`SELECT COUNT(DISTINCT run_date) AS days, COUNT(*) AS checks
                          FROM \`${DQ_TABLE}\` WHERE run_date >= DATE_SUB(CURRENT_DATE(), INTERVAL 7 DAY)`)[0];

  let body = `<p>Data Quality Watchdog, last 7 days: <b>${runs.checks}</b> checks across <b>${runs.days}</b> runs,
              <b>${fails.length}</b> failure(s).</p>`;

  if (fails.length === 0) {
    body += '<p>All checks passed. Nothing to do this week.</p>';
  } else {
    let explained = fails;
    try {
      // One short explanation per failure, written by Gemini inside BigQuery
      explained = runQuery_(`
        SELECT f.*, AI.GENERATE(
          CONCAT('You are a data quality assistant. In 2 short sentences, explain this failed check for a ',
                 'non-technical analytics team and suggest the first thing to look at. ',
                 'If the value found looks within the expected limit, say the numbers do not show a clear ',
                 'problem and suggest checking the check itself. Check: ', check_name, '. Table: ', table_name,
                 '. Value found: ', CAST(value_found AS STRING), '. Threshold: ', threshold, '. Details: ', details),
          connection_id => '${AI_CONNECTION}', endpoint => 'gemini-2.5-flash').result AS explanation
        FROM (
          SELECT run_date, check_type, check_name, table_name, value_found, threshold, IFNULL(details, '') AS details
          FROM \`${DQ_TABLE}\`
          WHERE result = 'FAIL' AND run_date >= DATE_SUB(CURRENT_DATE(), INTERVAL 7 DAY)
        ) f ORDER BY run_date, table_name`);
    } catch (e) {
      body += '<p><i>(AI explanations unavailable this week; showing raw results.)</i></p>';
    }
    body += htmlTable_(explained, ['run_date', 'check_name', 'table_name', 'value_found', 'threshold', 'explanation'].filter(
      c => c !== 'explanation' || explained[0].explanation !== undefined));
  }
  body += `<p>Dashboard: <a href="${DASHBOARD_URL}">${DASHBOARD_URL}</a></p>`;

  MailApp.sendEmail({ to: RECIPIENTS, subject: `DQ Watchdog weekly digest: ${fails.length} failure(s)`, htmlBody: body });
}

/** Daily: email only when today's run has a failure. */
function dailyFailureAlert() {
  const fails = runQuery_(`
    SELECT check_type, check_name, table_name, value_found, threshold, IFNULL(details, '') AS details
    FROM \`${DQ_TABLE}\` WHERE result = 'FAIL' AND run_date = CURRENT_DATE() ORDER BY table_name`);
  if (fails.length === 0) return;   // nothing to report
  const body = `<p>Today's Data Quality Watchdog run has <b>${fails.length}</b> failed check(s).</p>` +
               htmlTable_(fails, ['check_name', 'table_name', 'value_found', 'threshold', 'details']) +
               `<p>Full explanation in Monday's digest. Dashboard: <a href="${DASHBOARD_URL}">${DASHBOARD_URL}</a></p>`;
  MailApp.sendEmail({ to: RECIPIENTS, subject: `DQ Watchdog ALERT: ${fails.length} failed check(s) today`, htmlBody: body });
}
