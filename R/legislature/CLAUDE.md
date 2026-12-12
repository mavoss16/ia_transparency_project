# Iowa Legislature

Bill tracking, legislator voting records, committees, weekly activity, and lobbyist declarations, currently for the 91st General Assembly (2025–2026). This is the live domain and the architectural reference for the others. Templates live in `site/templates/` and `site/templates/session/`; this file covers them too.

Migrated from the standalone `iowa_legislature` repo on 2026-07-05 via `git filter-repo` + merge, so full history is here (`git log --follow` works across the move).

## Data flow

```
LegiScan API → 01_incremental_update.R → legiscan/ga{N}/json/
               01c_generate_csvs.R     → legiscan/ga{N}/derived/*.csv
                                              ↓
               02_process_votes.R           → data/legislature/ga{N}/votes/*.rds   (functions in 02a)
               02b_legislator_similarity.R  → data/legislature/ga{N}/votes/similarity_*.rds
               03_bill_relationships.R      → data/legislature/ga{N}/bills/groups.rds   (03a resumes the scrape)
               04_lobbyist_declarations.R   → data/legislature/ga{N}/lobbying/*.rds      (04a: legislator–client alignment; 04b: clients.rds; 04c: organization tables, run after 05)
               05_salience_scores.R         → data/legislature/ga{N}/bills/salience.rds
               06_weekly_activity.R         → data/legislature/ga{N}/bills/bill_actions.rds
                                              ↓
               site/templates/*.qmd + site/templates/session/*.qmd (each takes `ga`)
                                              ↓
               render.R (incremental) → docs/
```

`run_pipeline.R` runs 01 → 03, then 06, then the validation gate, then render; logs to `logs/legislature/`. **The gate** (`validate.R`, `validate_legislature_data()`) checks keys, joins, statuses and row counts against the last passing run (`pipeline_internal/validation_counts.csv`; a drop over 2% fails). A failed check stops the pipeline before render, and the daily workflow commits nothing when `logs/legislature/VALIDATION_FAILED` exists; warnings are only logged. When a step starts writing a new output, add checks for it. Run `check_legislature_data(ga)` to see the table without stopping. **Stale-data alert:** `check_freshness.R`, run daily by `.github/workflows/freshness-check.yml` (base R and `here` only, no renv), fails when no run has pulled from LegiScan in 48 h or, between Jan 8 and May 31, when the newest bill action is over 4 days old; it checks nothing while `CURRENT_GA` is frozen. **LegiScan can miss an action for good** (HF 2801's signing): its `change_hash` doesn't move, so a re-pull never brings it. The gate warns about any HF/SF waiting on the Governor over 30 days; add the missing action to `data/legislature/history_overrides.csv` (ga, bill, date, chamber H/S, verbatim journal text, source URL, note). `add_history_overrides()` in `utils.R` puts it into every history reader (`01c`'s CSVs, `03`'s statuses, the bill page), and the bill's render hash includes it. The gate also warns when LegiScan catches up, so the row can go. `.github/workflows/daily-update.yml` runs it daily. **Lobbying (`04`, `04a`, `04b`, `05`, `04c`) is not in `run_pipeline.R`**: `run_lobbying.R` runs them in that order (a full scrape, then derived data, then organization, index and bill pages), weekly in `.github/workflows/lobbying-update.yml` (a manual run's `ga` input does an earlier session, then re-renders the archived indexes whose data changed). `05` (salience) runs only there. Lobbying was fully re-scraped 2026-10-31 (42k client declarations through 2026-10-05; 92k lobbyist filings from 572 lobbyists). A lobbyist often has two filings for the same client and bill, one per session year. `04` decides what to re-scrape from the LegiScan `change_hash`, which doesn't change when a declaration is filed on an idle bill, so re-scrape everything for a complete snapshot. The declarations page shows only the 50 newest rows; `scrape_lobbyist_declarations()` fetches the rest through the page's "load all" POST (`fetch_all_declaration_rows()`) whenever a bill has 50, so never parse the page alone. The scrape writes `lobbyist_filings.rds` (one row per lobbyist, client and bill, with the lobbyist's legis.iowa.gov `personID` as `lobbyist_id`); `lobbyist_declarations.rds` (one row per client and bill, the client's latest position) is rebuilt from it by `client_declarations()`, and is what bill pages, `04a`, `05` and the render digests read. Bills not yet in the filings keep their old declaration rows. `04b` builds `clients.rds` (filed name → `client_name`, `client_slug`, `client_type`); client names come from the source's registry, so the 91st needed no merging, only display cleanup. Hand fixes (renames, exclusions) go in `data/legislature/lobbying_client_overrides.csv`, shared across sessions; check it for renamed organizations when a new session's filings land. `04c` builds the organization-page tables at the bill-group level (each organization counted once per group, at its latest declaration, as in `05`); outcome rates cover substantive bills only and are always shown against `outcome_baseline.rds`, because Undecided bills became law more often than supported ones. `04a` also saves every legislator–organization pair to `legislator_client_alignment_all.rds` (keyed by filed client name, not slug).

**A new session starts with no roll calls**, so `votes.csv` and `rollcalls.csv` can be header-only. Read them with `read_ga_csv(name, ga)` (`session.R`), which fixes their column types; plain `read_csv` reads an empty file as character columns and every join on `people_id` fails. `01` syncs the session's people (members and committees) with one `getSessionPeople` call per run, so no bulk download is needed to start a session. **legis.iowa.gov serves its newest GA when asked for one it doesn't have** (`ga=92` in December 2026 returned the 91st's pages); scrapers check `wrong_session_page()` (`utils.R`) and treat such a page as a failed fetch. Switch-day steps: [`notes/legislature/2026-12-12_92nd-switch-runbook.md`](../../notes/legislature/2026-12-12_92nd-switch-runbook.md).

**Roll call dates come from `derived/rollcalls.csv`, never the raw JSON.** LegiScan dates some roll calls `0000-00-00` (806 in the 90th GA, 7 in the 91st, and the live API agrees); `01c`'s `repair_rollcall_dates()` fills them from bill history and records how in `date_source` (`legiscan` / `history` / `estimated`). `02` and the bill template join those dates; new code that needs a vote date should too.

Other files: `session.R` (session settings, below), `maps.R` (Leaflet maps), `utils.R` (status rules, turnover, scrapers), `ui_helpers.R` (legislature UI layer), `simplify_districts.R` (district geometry from `data/legislature/archive/Districts/`), `archive/` (deprecated, incl. `old_pipeline/`).

## Sessions are a setting

`session.R` holds `CURRENT_GA` and `ga_paths(ga)`; every pipeline function and template takes a `ga` argument (templates: `ga: null` = current session). Data lives in `legiscan/ga91/` and `data/legislature/ga91/`; the folder carries the session. `legiscan_session_id(ga)` reads `data/legislature/legiscan_sessions.csv` and fills it from `getSessionList` on a miss. Shared across sessions: `data/legislature/districts/` (keyed by district plan) and `pipeline_internal/pipeline_runs.rds`. A session in `FROZEN_GAS` is final: `incremental_update()` refuses to write to it, and `run_pipeline()` returns at once while `CURRENT_GA` is frozen. Rendering a frozen session is still allowed.

**URLs:** bills at `docs/legislation/ga91/HF1.html`, committees at `docs/committees/ga91/…`, lobbying organizations at `docs/lobbying/ga91/{client_slug}.html` (index `site/lobbying/index.qmd`). Legislators get one **career page** at `docs/legislators/{rep|sen}-{name}-{people_id}.html` (`people_id` spans sessions). It shows the person's latest session from `legislator_sessions()`, plus Elections and an "Earlier sessions" list. When that session isn't `CURRENT_GA` the page says "Former" and names the session; those digests carry `CURRENT_GA`, so the switch to a new session re-renders exactly the leavers. Build legislator links only with `get_legislator_filename()` (first + last name, not the display name). Each earlier session gets an **archive page** under the same filename at `docs/legislators/ga91/…`, rendered once by `render_legislator_archives()`. A filename that changed between sessions (the chamber prefix) gets a redirect stub from `write_legislator_redirects()`, because frozen pages still link to the old name. The two legislator templates share three partials (`site/templates/_legislator_{data,summary,tabs}.qmd`; the `_` keeps Quarto from rendering them alone). Each template sets `up` (its depth below `docs/`) before including them. The bill and committee templates live in `site/templates/session/` so Quarto's relative `site_libs`/navbar paths come out `../../`: **a page must end up exactly as deep as it rendered.** Build links with `bill_dir_href(ga, up)`. Manifest keys for bills and committees are `ga91/HF1`. **Bill and committee pages name their session** in the title ("HF 2150 · 90th General Assembly"), a bill's breadcrumb (linking `legislation/ga{N}.html`) and a committee's meta row, because numbers and names repeat across sessions. The current session's `legislation/ga{N}.html` is a redirect stub to `index.html` (`write_session_index_stub()`, from `render_all_bills()`) until the switch renders the real archive over it. Pages rendered before 2026-12-12 were brought up to date by `patch_session_labels()` in `R/patch_rendered_pages.R`.

**Section indexes across sessions:** the Legislation, Legislators and Lobbying indexes take a `ga` param. The current session renders at `index.html` in the project render; each earlier session renders once, beside it, at `docs/{section}/ga91.html` (same depth, so relative paths hold), from `render_session_archives()` at the start of `render_site()`. Those pages re-render when the section's `.qmd`, its session list, or that session's data files change (manifest type `session_index`, `session_index_digest()`). **When a section index starts reading a new file, add it to `SESSION_INDEX_DATA` in `render.R`.** Edits to helpers the page sources don't trigger it, so force them with `render_session_archives(force = TRUE)`. `session_nav()` draws the switcher under each hero once a section has two sessions (`section_gas()` decides which sessions qualify). The weekly activity archive lists every session's weeks on one page instead. On an earlier session's Legislators page, members who served again link to their `legislators/ga91/` archive page.

**Rollout (done 2026-10-30):** all 4,231 bills and 36 committees render at `ga91/` URLs; the old flat pages and their manifest rows were removed, so the pre-session URLs (`docs/legislation/HF1.html`) now 404. Rollout log and rollback (tag `pre-multisession` on `2e94fae8`): [`notes/legislature/2026-10-25_multi-session-rollout-rollback.md`](../../notes/legislature/2026-10-25_multi-session-rollout-rollback.md).

**Phase 1** (freeze the 91st, switch to the 92nd, cross-session legislator pages and archives) is tracked in [`ROADMAP.md`](../../ROADMAP.md). LegiScan has Iowa back to the 83rd GA (2009–10). Phases 0–3 and open decisions: [`notes/legislature/2026-10-24_multi-session-plan.md`](../../notes/legislature/2026-10-24_multi-session-plan.md).

## Page weight and maps

Profiled 2026-10-25: bill pages were 756 MB, 58% of it Leaflet district geometry re-embedded in every vote map. All maps now draw shared geometry via `maps.R` (`district_map()`, `vote_map()`); per-plan scripts are committed in `data/legislature/districts/web/` and Quarto copies them once to `docs/site_libs/ia-districts-*`. Each map is 5–7 KB (was ~264–353 KB). Regenerate with `write_district_scripts()` and bump `DISTRICT_SCRIPT_VERSION` if the lines change. `ga_district_plan()` maps a GA to its plan (only plan2021, in force from the 90th GA, is set up). Basemap is `addTiles()` (OSM); CARTO's free tiles now require an API key.

## Rendering

```r
source("R/legislature/render.R")
render_status()             # what needs rendering
render_site()               # incremental render (only changed items)
render_site(force = TRUE)   # full re-render
test_render()               # 5 bills, 5 legislators, 3 committees, 2 weeks
render_all_weeks()          # weekly activity pages → docs/activity/ (incremental)
render_index_pages()        # only the index pages (includes the activity archive)
clear_manifest()            # force full re-render next time
```

- `render_manifest.csv` (repo root) tracks LegiScan `change_hash` (bills), `person_hash` plus an election-results digest plus `legislator_data_digests()` (legislator career pages, type `legislator`), `person_hash` plus `committee_data_digests()` (committees) and `person_hash` alone (archive pages, type `legislator_archive`, keyed `ga91/{people_id}`). Weeks use `week_digests()`: a fingerprint of the week's actions, its groups' lead/status/title, its neighbour links, and (newest week) the data-through date. `render_site()` renders weeks after the index pages and before the bills.
- Lobbying organization pages (type `organization`, keyed `ga91/{client_slug}`) render incrementally on `organization_digests()`: the organization's rows in `organization_bills`, `organization_lobbyists` and `legislator_client_alignment_all`, plus the session baseline. They render in `run_lobbying()` or `render_backlog()`, **not** in `render_site()`, and take ~23 s each (~6½ h for all 1,003).
- **Legislator and committee pages render only when their data digest changes** (since 2026-11-01; before, they were forced nightly, ~115 min). The digests hash each page's own rows of every input it reads (`legislator_data_digests()`, `committee_data_digests()` in `render.R`). **When a legislator or committee template starts reading a new input, add it to the digest**, or the pages go stale. Committee roll calls are matched by `committee_rollcalls()` in `utils.R`, shared by the template and the digest.
- Legislator pages carry electoral history from the elections domain (`R/elections/legislator_history.R`, `R/elections/ui_helpers.R`; data `data/elections/processed/legislative_results.rds`). Re-running the elections `02`/`03` scripts changes those pages' hashes.
- CI stops starting bill pages after `RENDER_TIME_BUDGET_MINUTES` (150); unreached bills render next run.
- **An earlier session's data goes live in part on the next daily run.** `render_site()` renders, for every session on disk, the section indexes, weeks, legislator career and archive pages, but bills and committees only for `CURRENT_GA`. Render a backfilled session's bills and committees with `render_backlog(ga = 90)` (the Render Backlog workflow's `ga` input); `force` there clears only that session's manifest rows.
- Backfilled sessions come from LegiScan's bulk dataset, whose person records have no `bio` block. Read nested JSON fields with `pluck()`, not `$`: `legislator$bio` partial-matches `bioguide_id` and errors.
- `.claude/launch.json` has a `docs-preview` static server on port 8642 for visual QA of `docs/`. The port is hardcoded, so if 8642 is taken the preview tool picks a port nothing listens on; browse to `http://localhost:8642` directly.
- Preview the Quarto project with `quarto preview site/`.

## Bill status rules

All in one place: `classify_action()` / `get_bill_status_from_history()` / `STATUS_LEVELS` in `utils.R`. `Resolution adopted` counts as floor passage; "Committee report, recommending amendment and passage." counts as committee passage; item-vetoed bills ("Item vetoed, signed by Governor.") count as "Signed by Governor" (bill pages still show the raw text). The scale is sentence case and ends in three states: "Vetoed", "Signed by Governor", and "Adopted" (HR/SR once their chamber adopts, HCR/SCR once both do; `get_bill_status_from_history()` takes the bill number to tell them apart). Joint resolutions stop at "Passed both chambers". "Passed both chambers" means the chambers agreed on one text (`chambers_agree()`), not just a floor passage in each: a bill the second chamber amended stays at "Passed one chamber" until the first concurs, repasses it or adopts a conference report (19 bills in the 90th–91st died that way, e.g. HF 524). `names(STATUS_LEVELS)` is the display order everywhere; `status_track()` gives the bill-page stepper its per-type steps. The home card "Passed, Not Signed" counts HF/SF only.

Bill groups link every committee renumbering ("renumbered as HF 123") at graph-build time, since the scraped related-bills list misses some. Mid-session member replacement logic is one helper, `classify_district_turnover()` in `utils.R` (works within one session; check it at the start of a new one).

## Site components

`ui_helpers.R` here is the legislature UI layer (it sources the shared `R/ui_helpers.R`): `clean_bill_title`, `status_pill`, `vote_pill`, `ui_paired_bars` (its legend names bills), `ui_profile_header` (hardcodes DEMOCRAT/REPUBLICAN), and the `legislator_table()` reactable.

- **Redesign** (2026-07-08/09) of home, legislation, legislators, bill and legislator pages, from the handoff now in `notes/legislature/design_handoff_iowa_legislature/`; `site/custom.scss` and `ui_helpers.R` came from its `quarto_starter/`. Party colors R `#A8433A` / D `#3F5B93` (vote-map Nay tints R `#DCB4B0`, D `#B2BDD4`). Plan and logs: `notes/legislature/2026-07-08_legislature-redesign.md`, `notes/site/2026-07-15_impeccable-design-pass.md`.
- **Tables (2026-10-27): no legislature page uses gt.** Small tables use `ui_table()`, empty states `ui_empty()`; never `cat()` in a normal chunk (knitr prints it as a code block). Searchable tables use plain `reactable()`: committee lists and the legislation index, which draws links, pills and dates with one JS renderer per column (8.0 → 0.97 MB). **`status_pill_js` and `position_pill_js` (in `ui_helpers.R`) mirror `status_pill()` and `position_pill()`; keep each pair in step.** Position pills are outlined so a lobbying position never reads as a bill status. Pages rendered before 2026-10-27 keep gt until they re-render. Log: [`notes/legislature/2026-10-27_tables-off-gt.md`](../../notes/legislature/2026-10-27_tables-off-gt.md).
- **Weekly summary** (critique 28/40, no P1s): period events render with `event_chips()` (outlined, furthest first, "+ N earlier steps"); filled pills mean current status only. `custom.scss` gives every reactable visible `:focus-visible` rings and a 32px expander (only the week page was tested). Design: [`notes/legislature/2026-10-24_weekly-activity-summary.md`](../../notes/legislature/2026-10-24_weekly-activity-summary.md).
- Reactable still looks like its defaults until `ia_reactable_theme()` exists (see `ROADMAP.md`).

The "Similar legislators" 404 is fixed in the template (2026-10-27); live pages keep the broken links until they re-render.

## Salience indicators

`05_salience_scores.R` → `salience.rds`: **separate, citable indicators, deliberately not blended into one number** (the old weighted composite is `archive/05_salience_scores_composite.R`). All at the **bill group level**:

- **Lobby heat** — UHERO's Heat Score (Gordner & Moore 2025): minority-side share, 0–0.5, on **For + Against only** (Undecided is ~54% of declarations); no band below `MIN_POSITIONED` (5). UHERO's cutoffs (<0.10 / 0.10–0.30 / ≥0.30) but **our labels: One-sided / Leaning / Divided**, because a low score means lobbyists didn't disagree with each other, not that the bill was uncontroversial. One-sided bills carry `lobby_lean`.
- **Vote heat** — the same formula on the group's most contested passage vote, plus its party-division label.
- **Stage** — furthest step on the six-step status scale.
- **Bill class** — `resolution` / `commemorative` (narrow title pattern) / `substantive`, after the SLES commemorative tier.
- **Attention** — organizations declaring, hearings, amendments, fiscal note (`Fiscal Note` and `Fiscal Note/Analysis`).

`most_contested_bills()` gives the two-axis ordering with no weights. **Not displayed anywhere on the site yet.** Sources: `notes/legislature/2026-10-24_salience-precedents.md`, `notes/legislature/2026-05-17_salience-score.md`.

## Key packages

`readr`, `dplyr`, `tidyr`, `stringr`, `purrr`, `jsonlite`, `reactable`, `leaflet`, `quarto`, `here`, `rvest`, `httr2`, `ggparliament`
