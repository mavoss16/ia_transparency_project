# Switching to the 92nd General Assembly (runbook)

A plan doc, updated in place through the switch. Decided 2026-12-12: the 91st is frozen on switch day, in the same commit that sets `CURRENT_GA = 92`. No salience indicators at the 92nd's start.

## When

When LegiScan lists the 92nd. On 2026-12-12 `getSessionList` still ended at the 91st (session 2177, `sine_die` 1). The Legislature convenes on **Monday, 11 January 2027**.

To check, run this in R with `LEGISCAN_API_KEY` set:

```r
source("R/legislature/session.R")
legiscan_session_id(92)   # errors until LegiScan has it; then caches the ID
```

Until then, from **8 January** the stale-data alert fails daily: the 91st is not frozen yet, and its newest action is from October. Treat that as "the switch is due" rather than a broken pipeline.

## Before switch day

- [x] The `gh-pages` deploy is live (2026-12-13) ([runbook](../site/2026-12-13_gh-pages-deploy.md)). The switch renders several hundred pages, and those shouldn't land in main's history.
- [ ] The dry-run fixes below are merged. Without them the first 92nd run fails at `01c`.
- [ ] The 91st's last loose ends are done, because nothing changes after the freeze:
  - The gate's Governor-wait warning is clear.
  - A final lobbying run has pulled the 91st's last declarations.

## Switch day

1. `git pull --ff-only`. Check that no pipeline workflow is running or queued.
2. Run `legiscan_session_id(92)` and check that the new row in `data/legislature/legiscan_sessions.csv` reads "92nd General Assembly".
3. **One commit.** Set `CURRENT_GA <- 92L` and `FROZEN_GAS <- 91L` in `R/legislature/session.R`, and add the session-ID row. Push it.
4. **First load:** run **Daily Update** by hand. No bulk download is needed: LegiScan's dataset lags weeks behind a new session.
   - `incremental_update()` creates `legiscan/ga92/`.
   - One `getSessionPeople` call fetches every member and committee.
   - Every bill on the master list is fetched (a few dozen on the first day).
   - The run then renders. See "What the first render does" for its size and timing.
5. **Election links for new members.** Set `LEGISCAN_SESSIONS <- c(91, 92)` in `R/elections/legislative_results/03_match_legislators.R`, then run `03`. New members link to the 2026 races they won, matched by seat. Check `data/general/candidate_legislators_review.csv`. Their career pages re-render on the next daily run, because the election digest changes.
6. **Check the live site:**
   - The home page leads with the 92nd.
   - `legislation/ga91.html` is the real 91st archive, not the redirect stub, and `legislation/ga92.html` redirects to the index.
   - The session switchers on the Legislation, Legislators and Lobbying indexes list three sessions.
   - A departing member's page reads "Former" and names the 91st.
   - A returning member's page shows the 92nd, with the 91st under "Earlier sessions" linking to `legislators/ga91/…`.
   - A new member's page renders.
   - A member who changed chambers has a career page under the new prefix, plus a redirect stub from the old filename.
   - A 92nd bill page's title and breadcrumb name the 92nd.
7. Run the Freshness Check by hand. It should pass.

## What the first render does

The switch-day daily run renders more than any normal night, all of it in `render_site()`:

| Pages | Why | Count (estimate) |
|---|---|---|
| Section archives: `legislation/`, `legislators/` and `lobbying/` `ga90.html` and `ga91.html` | Their switchers gain a session; `ga91.html` replaces the redirect stub | 6 |
| Project pages (home, indexes, activity archive, about, status) | The session changed | ~14 |
| 92nd bills and weeks | New | dozens |
| Legislator career pages | Every current member (new session data), and every former member (their digest carries `CURRENT_GA`) | ~200 |
| 91st archive pages, `legislators/ga91/…` | Every returning member | ~130 |
| 92nd committees | New | ~36 |

CI renders a legislator page in about 21 seconds: the 90th's 150 legislator pages took 52 minutes on 2026-12-12. That puts the legislator pages at about 2 hours, and the whole run at about 2½–3 hours, inside the daily job's 300-minute limit. Bills are budgeted at 150 minutes and the rest isn't, so if the run looks tight, start **Render Backlog** with `legislators` the same day instead of waiting.

## Rollback

Before anything is published: revert the switch commit. The 91st is unfrozen again, and the daily run picks up where it left off.

After the first render is published:
1. Revert the switch commit and push.
2. Run Render Backlog for `legislators` and `index`, so the 91st pages read as current again.

The rendered 92nd bill pages can stay; nothing links to them once the index pages are back on the 91st.

## Dry run (2026-12-12)

Rehearsed in a throwaway worktree. The switch commit was applied as above, and the 92nd was simulated from a slice of the 91st:
- 40 bills (HF 1–20, SF 1–20) with only their introduction, dated January 2027; two of them prefiled in December 2026.
- No roll calls.
- 20 departing members replaced by new people.
- One representative moving to a departing senator's seat.

### Found and fixed

| Step | What broke | Fix |
|---|---|---|
| `01c` | No roll calls: `rollcalls.csv` was built with no columns, and the date repair crashed. | `EMPTY_ROLLCALLS` / `EMPTY_VOTES` give the CSVs their columns. |
| `02` | Empty vote folder: the roll-call metadata had no columns. | `load_roll_call_metadata()` returns a typed empty table. |
| `02`, digests, templates | `read_csv` reads a header-only file as character columns, so every join on `people_id` failed. | `read_ga_csv()` in `session.R` reads `votes` and `rollcalls` with fixed types. Ten readers use it. Digests are unchanged (checked against the 91st). |
| `02b` | No pairs with 20 shared votes: the top-N table had no columns. | Typed empty table. This holds for the first weeks, not just the first day. |
| `03` | legis.iowa.gov lists related bills LegiScan doesn't have yet. They became group members with no row, so the gate failed. This also happens mid-session whenever LegiScan lags the Legislature's site. | `build_bill_groups()` keeps only edges between bills LegiScan has. The cached edge stays, so the link appears later. The 90th and 91st groups are identical. |
| `03` | `build_bill_groups(ga = 91)` didn't pass `ga` on, so with `CURRENT_GA = 92` the 91st lost its history overrides (HF 2801 fell back to "Passed both chambers"). | `ga` is now passed through `get_bill_status`, `get_all_bill_statuses`, `build_bill_groups`, `save_bill_groups` and `update_bill_groups`. |
| `01` | People were fetched only as bill sponsors, never committees. A new session started from the daily update would have had no record for members who hadn't sponsored yet, and none for any committee. (The 91st began from the bulk dataset.) | `sync_session_people()`: one `getSessionPeople` call per run writes any missing or changed record. It also adds the 91st's two committee sponsors that had no record (13763, 7092), so that gate warning clears and the 91st gains two committee pages. |
| `01` | `incremental_update()` assumed the session's folders existed. | It creates them. |
| Index pages | The project render also renders the six page templates with their default parameters (HF 856, the week of 2026-02-16, committee 7061, an organization). Four of those don't exist in a new session, and one failure stopped the whole render, home page included. Inline R in the templates' YAML titles reads data before any chunk runs, so the templates can't stop themselves. | `render_index_pages()` renders with the `pages` profile (`site/_quarto-pages.yml`), which leaves out `templates/**`. Single-page renders keep the default profile, so templates stay themed. |
| Lobbying index | The 92nd has no lobbying data until its first weekly run finds declarations. The index read missing `.rds` files, and with empty files it showed "Declarations through -Inf" and "NaN%". | With no rows it shows the hero, the session switcher and an empty state linking to the latest earlier session with declarations, then stops (`knit_exit()`). |
| `04a` | No floor votes: the top-N table had no columns, and the join on `people_id` failed. | Typed empty table. `04b`, `05`, `04c`, the organization pages and the index all ran with zero declarations. |
| `03`, `04` scrapes | **legis.iowa.gov serves its newest GA for one it doesn't have:** `ga=92` returned the 91st's bill histories and declarations, byte for byte. A scrape before the Legislature's site has the 92nd would copy 91st related bills and 557 declarations onto 92nd bill numbers. | `page_ga()` in `utils.R` reads which GA a page shows (the declarations selector, or the bill-history heading link). Both scrapers treat a page for another GA as a failed fetch: nothing is saved, and the bill is retried next run. Tested live: 92 is refused; 91 and 90 scrape as before. |
| Legislator pages | A VoteSmart link was built for ID 0, which LegiScan uses for "none" and may give new members. | No link for ID 0. |
| Archive pages | Every `legislators/ga90/` page printed "NULL" under the district map (live since the backfill). Archive pages set `district_extra` to NULL, and the partial printed it. | The partial prints it only when set. `patch_null_output()` in `R/patch_rendered_pages.R` fixed the 127 live pages; the patched markup matches a fresh render. |

Tests: `tests/testthat/test-new-session.R`.

### Checked and fine

- Validation: 22 checks pass on the 92nd. The 90th and 91st pass under `CURRENT_GA = 92`. The 91st's one warning is the committee-sponsor one fixed above.
- Freshness: passes on the 92nd two days after its newest action and fails at eight. The frozen 91st is skipped.
- District plan: `ga_district_plan(92)` is plan2021 with no change.
- `classify_district_turnover()` handles a session with no votes.
- `render_status()`: all 150 members, 36 committees, 40 bills and 2 weeks queue on switch day.
- Rendered and checked in the browser:
  - **Home** leads with the 92nd.
  - **Legislation:** the index has a three-session switcher. `ga91.html` is the real archive, and `ga92.html` is the redirect stub.
  - **Legislators:** the index shows "—" for vote stats with no votes.
  - **Lobbying:** the empty state.
  - **A 92nd bill page** names its session in the title and breadcrumb.
  - **Legislator pages:**
    - The chamber-switcher's career page lists the 91st and 90th under "Earlier sessions", linked to their archives, and the old `rep-` filename redirects.
    - A leaver's page reads "Former Representative" and names the 91st.
    - A new member's page renders with no votes or elections.
    - A returning member's `ga91/` archive page renders.
  - The project render (the `pages` profile) took under a minute.
- Not rehearsed: a real `incremental_update()` against a live 92nd session (LegiScan has none yet). The new pieces were tested against the 91st: `sync_session_people()` on a full and an empty people folder; the folder creation by inspection.

### Local renders and week pages

On Windows, `week_digests()` doesn't match CI's: 29 of the 90th's weeks and 36 of the 91st's look stale locally, with or without these changes, while CI re-renders only the newest week. It doesn't affect the site, but a local `render_site()` re-renders about 65 weeks.
