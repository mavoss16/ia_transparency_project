# 2026-12-12: fixes from the live-site review

A review of iowatransparencyproject.org found three errors in public pages. All three are fixed in code; see `ROADMAP.md` for the rollout.

## 1. "Passed both chambers" without agreement

`get_bill_status_from_history()` gave "Passed both chambers" to any bill with a floor passage in each chamber. When the second chamber amends a bill, the first must accept the amendment before it is enrolled; if it refuses, the bill dies having passed each chamber in a different form. HF 524 (91st) passed the House, passed the Senate with S-5013, and the House refused to concur on 2026-04-08; the site showed it as "Passed both chambers" and counted it on the home page's "Passed, Not Signed" card.

New helper `chambers_agree()` in `utils.R` reads the history in order: disagreement markers (an amendment arriving from the other chamber, a refusal, a concurrence "as amended", a conference committee appointed or reporting) against agreement markers (enrollment, "Sent to Secretary of State.", a plain concurrence, receding, an adopted conference report, or a later floor passage). Bills without agreement stop at "Passed one chamber".

Checks, on every bill JSON in both sessions:

- Statuses that changed: 10 in the 91st (HF 1037, 2596, 524, 530, 940; SF 2263, 2284, 2341, 27, 297) and 9 in the 90th (HF 2150, 2488, 314, 319; SF 2196, 2395, 2396, 2427, 507), all "Passed both chambers" → "Passed one chamber". No other bill changed.
- All 737 bills later enrolled (358 + 379) count as agreed on their history *just before* enrollment, so a bill that is waiting to be enrolled mid-session keeps "Passed both chambers". The first version missed HF 1003 and HF 2542, where the House adopted the Senate amendment by number ("Amendment H-8459, yeas 57, nays 28, adopted.") and passed the bill again. That's why a later floor passage counts as agreement.
- The home card "Passed, Not Signed" drops from 11 to 1 (HF 2801, sent to the Governor 2026-10-02 with no signature or veto on record).

The 90th's `groups.rds` was rebuilt locally (`save_bill_groups(ga = 90L, …)`, no scraping): 9 statuses and 29 group statuses changed; groups and membership are identical. The 91st's is rebuilt by the daily run. Bill pages re-render only on LegiScan's change hash or lobbying data, so the 57 affected bill pages (the 19 bills and their group members, which show each other's status) had their `render_manifest.csv` rows removed.

## 2. "Floor Votes, cast this session" counted absences

The legislator stat card showed the number of floor roll calls a member was recorded on, absences included, as votes cast. Claire Celsi showed "290, cast this session" beside 19.7% participation; she cast 57 (34 Yea, 23 Nay) and was absent for 233. The legislators index "Votes" column had the same count. Both now count Yea and Nay only: the card reads "Votes Cast 57 · Of 290 floor votes this session", the voting record line "290 floor votes, 57 cast", and the index column "Votes cast".

## 3. Compare page showed only OJS errors

`site/legislators/compare.qmd` passed data frames through `ojs_define()`, which sends them column-wise, and iterated over them as rows ("pair_data is not iterable"). It now `transpose()`s both. Its blue/orange/red score colours were replaced with the site's ink: high or low agreement is neither good nor bad, and the red sat close to the party colour. Light greys that failed contrast now use `$faint`. Verified locally: Dickey vs Petersen, 63.3% over 515 shared votes, both profile links resolve. Nothing on the site links to the page yet (roadmap **Decide**).
