# HF 2801's missing signing and the stale-data alert (2026-12-12)

## HF 2801

The site showed HF 2801 (91st, extraordinary session) as "Passed both chambers" and counted it on the home page's "Passed, Not Signed" card. legis.iowa.gov records "Signed by Governor. H.J. 1197." on 2026-10-02 (Acts Chapter 1001). LegiScan's live `getBill` record, checked through the API, still ends at "Reported correctly enrolled… sent to Governor. H.J. 1196." with the same `change_hash` as the local copy. A re-pull can't fix it, so it isn't a pipeline bug.

Fix: `data/legislature/history_overrides.csv`, a hand-kept list of actions LegiScan missed, read by `add_history_overrides()` in `utils.R`. It is applied wherever a bill's history is read:

- `01c` (bills.csv's last action, history.csv, and from there `06` and the home page)
- `03` (statuses and groups)
- the bill template

Two details:

- A bill with an override gets an extra fingerprint in its render hash, so adding a row re-renders the page.
- Rows go after the last action dated on or before them, never re-sorting LegiScan's history. LegiScan dates HF 2801's "Read first time… S.J. 1044." Oct 5, between actions from Oct 2.

The validation gate now warns about two things:

- An HF/SF still "Passed both chambers" more than 30 days after "sent to Governor". This is how the gap was found, and how the next one will be.
- An override that no longer matches a bill, or that LegiScan has since recorded.

Only HF 2801 is affected in the 90th and 91st. Pocket vetoes still have no status (ROADMAP).

## Stale-data alert

`R/legislature/check_freshness.R`, run daily at 20:23 UTC by `.github/workflows/freshness-check.yml`. A failed run emails the repo owner. It fails in two cases:

- No run has had a successful download step in 48 h (`pipeline_runs.rds`).
- Between Jan 8 and May 31, the newest action in history.csv is more than 4 days old.

It checks nothing while `CURRENT_GA` is frozen. It uses only base R and `here` and skips renv, so it still runs when the site setup breaks.

It was tested on the real run records: passing on Dec 12, and failing on Dec 8, the day after GitHub skipped the Dec 7 daily run. In-session cases were tested with fake history files.
