
library(dplyr)
library(janitor)
library(stringr)
library(lubridate)
library(purrr)

library(rvest)

source(here::here("R/legislature/session.R"))

#' Simplify vote descriptions into short category labels
#' @param desc Character vector of vote descriptions
#' @return Character vector of simplified labels
simplify_vote_desc <- function(desc) {
  case_when(
    str_detect(desc, "bill pass") ~ "Floor Passage",
    str_detect(desc, "rules be suspended") ~ "Rule Suspension",
    str_detect(desc, "resolution be adopted|Resolution.*be adopted") ~ "Resolution",
    str_detect(desc, "motion") ~ "Motion",
    str_detect(desc, "amendment") ~ "Amendment",
    TRUE ~ desc
  )
}

fill_empty <- function(x, default = NA) {
  if (is.null(x) || length(x) == 0) default else x
}

#' Format a bill number as an HTML link with spaced display name
#' @param bill_number Bill number string (e.g., "HF1", "SF23")
#' @param path_prefix Relative path prefix to the legislation directory (e.g., "../legislation/")
#' @return HTML anchor tag string
format_bill_link <- function(bill_number, path_prefix = "") {
  display <- str_replace(bill_number, "^([A-Z]+)(\\d+)$", "\\1 \\2")
  str_glue("<a href='{path_prefix}{bill_number}.html'>{display}</a>")
}

#' Generate a URL-friendly filename for a legislator
#' @param people_id Numeric ID for the legislator
#' @param people_df Optional dataframe of people (to avoid re-reading CSV)
#' @return Character string like "rep-dave-jacoby-6970" or "sen-jason-schultz-6973"
get_legislator_filename <- function(people_id, people_df = NULL) {
  if (is.null(people_df)) {
    people_df <- readr::read_csv(ga_csv("people"), show_col_types = FALSE)
  }

  person <- people_df |> filter(people_id == !!people_id)

  if (nrow(person) == 0) {
    return(as.character(people_id))
  }

  # Chamber prefix
  prefix <- if (person$role[1] == "Sen") "sen" else "rep"

  first_name <- tolower(person$first_name[1])
  last_name <- tolower(person$last_name[1])

  # Remove special characters and replace spaces with hyphens
  first_name <- str_replace_all(first_name, "[^a-z0-9]", "-")
  last_name <- str_replace_all(last_name, "[^a-z0-9]", "-")

  # Remove multiple consecutive hyphens and trim
  first_name <- str_replace_all(first_name, "-+", "-") |> str_trim()
  last_name <- str_replace_all(last_name, "-+", "-") |> str_trim()

  paste0(prefix, "-", first_name, "-", last_name, "-", people_id)
}

#' Generate a URL-friendly filename for a committee
#' @param people_id Numeric ID for the committee (from people.csv)
#' @param people_df Optional dataframe of people (to avoid re-reading CSV)
#' @return Character string like "house-commerce-7061" or "senate-judiciary-7121"
get_committee_filename <- function(people_id, people_df = NULL) {
  if (is.null(people_df)) {
    people_df <- readr::read_csv(ga_csv("people"), show_col_types = FALSE)
  }

  person <- people_df |> filter(people_id == !!people_id)

  if (nrow(person) == 0) {
    return(as.character(people_id))
  }

  # Chamber prefix
  chamber <- if (person$role[1] == "Sen") "senate" else "house"

  # Committee name from the name field
  committee_name <- tolower(person$name[1])
  committee_name <- str_replace_all(committee_name, "[^a-z0-9]", "-")
  committee_name <- str_replace_all(committee_name, "-+", "-")
  committee_name <- str_replace(committee_name, "^-", "")
  committee_name <- str_replace(committee_name, "-$", "")

  paste0(chamber, "-", committee_name, "-", people_id)
}

#' Each bill's status on the site's own scale (03's groups.rds), for bill
#' lists that would otherwise show LegiScan's status_desc ("Engrossed").
#' Empty until 03 has run for the session; callers fall back to status_desc.
#' @return tibble(bill_number, site_status)
bill_site_statuses <- function(ga = CURRENT_GA) {
  path <- file.path(ga_paths(ga)$bills, "groups.rds")
  if (!file.exists(path)) return(tibble(bill_number = character(), site_status = character()))
  readRDS(path) |> select(bill_number = bill, site_status = status)
}

#' Committee pages for a session: one row per committee with its page's
#' filename and display name ("House Ways and Means"). LegiScan names
#' committees "Ways And Means"; the display name lowercases the joiner.
#' @param people people.csv for the session
committee_pages <- function(people) {
  people |>
    filter(is.na(first_name) | first_name == "", committee_id > 0) |>
    mutate(
      chamber = if_else(role == "Sen", "Senate", "House"),
      display_name = committee_display_name(name),
      filename = map_chr(people_id, \(id) get_committee_filename(id, people))
    ) |>
    select(people_id, committee_id, chamber, display_name, filename)
}

#' A committee's own roll calls, confirmed ones only: the description names
#' it ("{Chamber} {Committee Name} Report") AND the bill was referred to it.
#' LegiScan's descriptions often name the wrong committee (a Ways and Means
#' vote labelled Agriculture; only 993 of the 91st's 1,734 committee votes
#' pass both tests), so the label alone isn't trusted. This drops correct
#' votes on committee-drafted bills, which have no referral, until votes are
#' matched by who voted (ROADMAP.md). The people record and the descriptions
#' disagree on "&" vs "And" (Senate Ways & Means), so either matches either.
#' Used by the committee page and its render digest.
#' @param rollcalls Roll calls with a description column
#' @param committee_name Committee name from people.csv
#' @param role "Sen" or "Rep" from people.csv
#' @param referred_bill_ids bill_ids referred to the committee (referrals.csv)
committee_rollcalls <- function(rollcalls, committee_name, role, referred_bill_ids) {
  chamber_name <- if (role == "Sen") "Senate" else "House"
  name_pattern <- str_replace_all(committee_name, regex("\\s+(and|&)\\s+", ignore_case = TRUE), " (and|&) ")
  vote_pattern <- as.character(str_glue("{chamber_name}.*{name_pattern}.*Report"))
  rollcalls |>
    filter(str_detect(description, regex(vote_pattern, ignore_case = TRUE)),
           bill_id %in% referred_bill_ids)
}

parse_district_number <- function(district_str) {
  as.numeric(stringr::str_extract(district_str, "\\d+$"))
}

#' Identify mid-session replacements among legislators sharing a district.
#'
#' When a legislator resigns or dies, LegiScan adds their replacement to the
#' same role + district, creating a duplicate. The one who stopped voting first
#' is the "former" member. Used by the index pages (to drop former members from
#' active counts) and the legislator template (to show a succession notice).
#'
#' @param people    data frame with people_id, role, district
#' @param votes     data frame with people_id, roll_call_id
#' @param rollcalls data frame with roll_call_id, date
#' @return tibble with one row per person in a duplicated role+district:
#'   people_id, role, district, is_former (logical), counterpart_id
#'   (the other member of the pair, or NA for groups other than 2).
classify_district_turnover <- function(people, votes, rollcalls) {
  last_vote_dates <- votes |>
    left_join(rollcalls |> select(roll_call_id, date), by = "roll_call_id") |>
    group_by(people_id) |>
    summarize(last_vote_date = max(date, na.rm = TRUE), .groups = "drop")

  dup_districts <- people |>
    count(role, district) |>
    filter(n > 1)

  people |>
    semi_join(dup_districts, by = c("role", "district")) |>
    left_join(last_vote_dates, by = "people_id") |>
    group_by(role, district) |>
    mutate(
      is_former = case_when(
        # Both have votes: the one who voted earlier is former
        all(!is.na(last_vote_date)) ~ last_vote_date == min(last_vote_date),
        # One has votes, one doesn't: the voter left and was replaced
        !is.na(last_vote_date) ~ TRUE,
        # No votes yet: this is the new replacement
        is.na(last_vote_date) ~ FALSE
      ),
      counterpart_id = if (dplyr::n() == 2) rev(people_id) else NA_integer_
    ) |>
    ungroup() |>
    select(people_id, role, district, is_former, counterpart_id)
}

# Bill stages in order of progression (higher = further along). This is the
# status scale used by the funnel, the status pills, and bill groups, and the
# names are in display order.
#
# The last three are end states. "Vetoed" ranks below "Signed by Governor" so
# a group whose companion was signed leads with the signed bill. "Adopted" is
# where a resolution's road ends (simple resolutions in one chamber,
# concurrent resolutions in both); it shares the top level with "Signed by
# Governor" because neither is further along than the other. Joint
# resolutions go to the Secretary of State, not the Governor, so they stop at
# "Passed both chambers".
STATUS_LEVELS <- c(
  "Introduced" = 1,
  "Passed subcommittee" = 2,
  "Passed committee" = 3,
  "Passed one chamber" = 4,
  "Passed both chambers" = 5,
  "Vetoed" = 6,
  "Signed by Governor" = 7,
  "Adopted" = 7
)

#' Stages a bill of this type can pass through, for the bill-page stepper.
#'
#' @param bill_number Bill number ("HF1", "HCR3")
#' @param status The bill's status (one of names(STATUS_LEVELS)); a vetoed
#'   bill's last step reads "Vetoed" instead of "Signed by Governor"
#' @return Character vector of stage names, in order
status_track <- function(bill_number, status = NA_character_) {
  early <- c("Introduced", "Passed subcommittee", "Passed committee")
  type <- str_extract(bill_number, "^[A-Z]+")
  if (type %in% c("HR", "SR"))   return(c(early, "Adopted"))
  if (type %in% c("HCR", "SCR")) return(c(early, "Passed one chamber", "Adopted"))
  if (type %in% c("HJR", "SJR")) return(c(early, "Passed one chamber", "Passed both chambers"))
  c(early, "Passed one chamber", "Passed both chambers",
    if (identical(status, "Vetoed")) "Vetoed" else "Signed by Governor")
}

#' Classify individual history actions into milestones.
#'
#' The single source of the action-text rules: bill status (furthest stage
#' reached) and the weekly activity summary both build on it.
#'
#' Notes on the vocabulary:
#' - Resolutions don't "pass"; they are adopted ("Resolution adopted."), which
#'   counts as floor passage in the chamber that adopted it.
#' - An item veto ("Item vetoed, signed by Governor.") counts as signed: the
#'   bill became law. Item-vetoed bills carry no separate "Signed by
#'   Governor." row, so without this they would stop at "Passed both
#'   chambers". The action text itself still says item-vetoed wherever the
#'   raw history is shown.
#' - A full veto ("Vetoed by Governor.") is the "Vetoed" end state.
#' - A committee that amends a bill reports "Committee report, recommending
#'   amendment and passage." — that is committee passage too (390 actions in
#'   the 91st GA, uncounted before 2026-10-24).
#' - House simple and concurrent resolutions are introduced with "Resolution
#'   filed, laid over under Rule 25." rather than "Introduced"; both count as
#'   introduction. (Introduction is the floor of the status scale, so this
#'   affects only per-action counts, never a bill's status.)
#'
#' @param action Character vector of action text
#' @return Character vector: "signed", "vetoed", "floor", "committee",
#'   "subcommittee", "introduced", or NA for procedural actions
classify_action <- function(action) {
  case_when(
    str_detect(action, "Signed by Governor|^Item vetoed, signed by Governor") ~ "signed",
    str_detect(action, "^Vetoed by Governor")                               ~ "vetoed",
    str_detect(action, "^Passed (House|Senate)|^Resolution adopted")        ~ "floor",
    str_detect(action, "Committee report.*(recommending (amendment and )?passage|approving bill)") ~ "committee",
    str_detect(action, "Subcommittee recommends.*(passage|amendment and passage)") ~ "subcommittee",
    str_detect(action, "^Introduced|^Resolution filed")                     ~ "introduced",
    .default = NA_character_
  )
}

#' Chamber in which a floor action happened.
#'
#' "Passed House" / "Passed Senate" name the chamber in the text; for
#' "Resolution adopted" the chamber comes from the history row itself.
#'
#' @param action  Character vector of action text
#' @param chamber Character vector of the history row's chamber, in either
#'   LegiScan JSON form ("H" / "S") or derived CSV form ("House" / "Senate")
#' @return "House", "Senate", or NA (also NA for non-floor actions)
floor_chamber <- function(action, chamber) {
  row_chamber <- case_when(
    chamber %in% c("H", "House")  ~ "House",
    chamber %in% c("S", "Senate") ~ "Senate",
    .default = NA_character_
  )
  case_when(
    str_detect(action, "^Passed House")       ~ "House",
    str_detect(action, "^Passed Senate")      ~ "Senate",
    str_detect(action, "^Resolution adopted") ~ row_chamber,
    .default = NA_character_
  )
}

#' Bill a committee renumbering created.
#'
#' "Committee report approving bill, renumbered as HF 123." — a study bill
#' (or a member bill replaced by a committee bill) continues under a new
#' number. Used as a grouping edge in 03 and to flag committee-originated
#' bills in 06.
#'
#' @param action Character vector of action text
#' @return Bill number ("HF123") or NA. A handful of 91st GA actions read
#'   "renumbered as ." with the number missing; those return NA.
parse_renumbered_target <- function(action) {
  str_extract(action, "renumbered as ([A-Z]+ ?[0-9]+)", group = 1) |>
    str_remove_all(" ")
}

#' Whether the two chambers have agreed on one text of a bill.
#'
#' A floor passage in each chamber is not enough for "Passed both chambers":
#' when the second chamber amends a bill, the first must concur (or a
#' conference report must be adopted) before the bill is enrolled. Bills
#' whose amendment was never accepted (HF 524 in the 91st GA: the House
#' refused to concur in the Senate amendment) passed each chamber in a
#' different form and stop at "Passed one chamber". In the 90th and 91st GA
#' every House or Senate file that reached agreement was later enrolled.
#'
#' Reads the history in order. Disagreement markers: an amendment arriving
#' from the other chamber ("Senate amendment H-8300 filed." on the House
#' side, "Message from House, with amendment S-5191." on the Senate side), a
#' refusal to concur, a concurrence "as amended" (which sends the bill back
#' again), and a conference committee being appointed or filing a report.
#' Agreement markers: enrollment, "Sent to Secretary of State." (joint
#' resolutions), a plain concurrence, receding, an adopted conference report,
#' and a floor passage (the first chamber can adopt the other's amendment by
#' number, "Amendment H-8459, yeas 57, nays 28, adopted.", and pass the bill
#' again, as with HF 1003 in the 91st). The chambers agree when there is no
#' disagreement marker, or when an agreement marker comes after the last one.
#'
#' @param action Character vector of action text, in history order
#' @return TRUE or FALSE
chambers_agree <- function(action) {
  concurred <- str_detect(action, regex("\\bconcurred\\b", ignore_case = TRUE))
  as_amended <- str_detect(action, regex("as (House |Senate )?amended", ignore_case = TRUE))
  disagree <- str_detect(action, regex(paste(
    "^(House|Senate) amendment [HS]-\\d+ filed",
    "^Message from (House|Senate),? with amendment",
    "refused to (concur|recede)",
    "conference committee (appointed|report filed)",
    sep = "|"), ignore_case = TRUE)) |
    (concurred & as_amended)
  agree <- str_detect(action, regex(paste(
    "enrolled",
    "^Sent to Secretary of State",
    "^(House|Senate) receded",
    "^Conference committee report adopted",
    "^Passed (House|Senate)",
    sep = "|"), ignore_case = TRUE)) |
    (concurred & !as_amended)

  last_disagree <- suppressWarnings(max(which(disagree)))
  if (!is.finite(last_disagree)) return(TRUE)
  any(which(agree) > last_disagree)
}

# -----------------------------------------------------------------------------
# History overrides: actions LegiScan never recorded
# -----------------------------------------------------------------------------

# LegiScan can miss an action for good: HF 2801 (91st) was signed 2026-10-02,
# but LegiScan's record still ends at "sent to Governor" and its change_hash
# never moved, so no re-pull brings the signing. Such actions are kept by hand
# in this file, one row per action, with the journal citation as the source:
#   ga, bill, date, chamber (H/S), action (verbatim journal text), source, note
# Every reader of a bill's history (01c's CSVs, 03's status, the bill page)
# goes through add_history_overrides(), so the action counts everywhere.
# The validation gate warns about bills waiting on the Governor past the
# deadline, which is how a missing action usually shows up.
HISTORY_OVERRIDES_PATH <- here::here("data/legislature/history_overrides.csv")

.history_overrides_cache <- new.env()

#' The hand-kept history overrides for one session
#' @param ga General Assembly number
#' @return Data frame: bill, date, chamber, action, source, note (possibly empty)
history_overrides <- function(ga = CURRENT_GA) {
  key <- as.character(ga)
  if (is.null(.history_overrides_cache[[key]])) {
    all <- if (file.exists(HISTORY_OVERRIDES_PATH)) {
      utils::read.csv(HISTORY_OVERRIDES_PATH, colClasses = "character", na.strings = "")
    } else {
      data.frame(ga = character(), bill = character(), date = character(), chamber = character(),
                 action = character(), source = character(), note = character())
    }
    .history_overrides_cache[[key]] <- all[all$ga == key, setdiff(names(all), "ga"), drop = FALSE]
  }
  .history_overrides_cache[[key]]
}

#' Append a bill's hand-kept actions to its LegiScan history
#'
#' Each row goes after the last action dated on or before it. LegiScan's own
#' order is kept even where its dates run backwards (it dates one HF 2801
#' action Oct 5 between two from Oct 2), so the history is never re-sorted.
#' An override LegiScan has since recorded (same date and action text) is
#' skipped, so the file never double-counts; the gate flags it for removal.
#'
#' @param history Data frame with at least date, action and chamber columns,
#'   or NULL (a bill with no history)
#' @param bill_number Bill number ("HF2801")
#' @param ga General Assembly number
#' @return The history with override rows appended; other columns are NA
add_history_overrides <- function(history, bill_number, ga = CURRENT_GA) {
  extra <- history_overrides(ga)
  extra <- extra[extra$bill == bill_number, , drop = FALSE]
  if (nrow(extra) == 0) return(history)

  if (!is.null(history) && nrow(history) > 0) {
    seen <- paste(history$date, str_squish(history$action))
    extra <- extra[!paste(extra$date, str_squish(extra$action)) %in% seen, , drop = FALSE]
    if (nrow(extra) == 0) return(history)
  }

  new_rows <- data.frame(date = extra$date, action = extra$action, chamber = extra$chamber)
  if (is.null(history) || nrow(history) == 0) return(new_rows)

  # Match the incoming history's columns and chamber coding ("H"/"S" in the
  # JSON, "House"/"Senate" once 01c has expanded it)
  if (any(history$chamber %in% c("House", "Senate"))) {
    new_rows$chamber <- c(H = "House", S = "Senate")[new_rows$chamber]
  }
  for (col in setdiff(names(history), names(new_rows))) new_rows[[col]] <- NA
  out <- as.data.frame(history)
  for (i in seq_len(nrow(new_rows))) {
    after <- max(c(0L, which(as.Date(out$date) <= as.Date(new_rows$date[i]))))
    out <- rbind(out[seq_len(after), , drop = FALSE], new_rows[i, names(out)],
                 out[seq_len(nrow(out) - after) + after, , drop = FALSE])
  }
  `rownames<-`(out, NULL)
}

#' Determine bill status (furthest stage reached) from its history.
#'
#' Resolutions end at "Adopted": a simple resolution (HR/SR) once its chamber
#' adopts it, a concurrent resolution (HCR/SCR) once both have. Without a
#' bill number every bill is treated as a bill or joint resolution. A bill
#' passed by both chambers in different forms stops at "Passed one chamber"
#' until they agree (see `chambers_agree()`).
#'
#' @param history_df Data frame with 'action' and 'chamber' columns
#' @param bill_number Bill number ("HF1"), used to tell resolutions apart
#' @return Character string, one of names(STATUS_LEVELS)
get_bill_status_from_history <- function(history_df, bill_number = NA_character_) {
  if (is.null(history_df) || nrow(history_df) == 0) {
    return("Introduced")
  }

  milestones <- classify_action(history_df$action)
  floor_chambers <- floor_chamber(history_df$action, history_df$chamber) |>
    na.omit() |>
    unique()

  type <- str_extract(bill_number, "^[A-Z]+")
  chambers_to_adopt <- case_when(
    type %in% c("HR", "SR")   ~ 1L,
    type %in% c("HCR", "SCR") ~ 2L,
    .default = NA_integer_
  )

  case_when(
    "signed" %in% milestones          ~ "Signed by Governor",
    "vetoed" %in% milestones          ~ "Vetoed",
    !is.na(chambers_to_adopt) &
      length(floor_chambers) >= chambers_to_adopt ~ "Adopted",
    length(floor_chambers) == 2 &
      chambers_agree(history_df$action) ~ "Passed both chambers",
    length(floor_chambers) >= 1       ~ "Passed one chamber",
    "committee" %in% milestones       ~ "Passed committee",
    "subcommittee" %in% milestones    ~ "Passed subcommittee",
    .default = "Introduced"
  )
}

items_to_df <- function(list){
  if(length(list) >= 1){
    map(list, function(item){
      item <- map(item, fill_empty)
      as.data.frame(item)
    }) |>
      bind_rows()
  } else{
    NULL
  }
}

#' Fetch and parse an HTML page from legis.iowa.gov
#'
#' Fetches with httr2 rather than rvest::read_html(url): a failed
#' read_html(url) leaves its curl connection open, and R allows 128, so a long
#' scrape with a few percent of failed requests crashes ("all 128 connections
#' are in use"; the GA 90 backfill on 2026-11-18). httr2 holds no connection
#' after the request, retries network failures and 429/5xx with backoff, and
#' reports why a page failed.
#' @param url Page URL
#' @param max_tries Attempts in all
#' @param timeout Seconds per attempt
#' @return An xml_document; errors once every attempt has failed
fetch_html <- function(url, max_tries = 3, timeout = 30) {
  resp <- httr2::request(url) |>
    httr2::req_timeout(timeout) |>
    httr2::req_retry(max_tries = max_tries, retry_on_failure = TRUE,
                     backoff = \(attempt) 2^attempt) |>
    httr2::req_perform()
  xml2::read_html(httr2::resp_body_string(resp))
}

#' The General Assembly a legis.iowa.gov page shows
#'
#' Asked for a General Assembly it doesn't have yet, legis.iowa.gov serves the
#' newest one it has instead: in December 2026, ga=92 returned the 91st's bill
#' histories and declarations, byte for byte. Scrapers check this before
#' saving anything. The declarations page marks its session in the selector
#' (`li.selected[data-ga]`); a bill history page links its heading to the bill
#' (`BillBook?ga=91&ba=HF 1`).
#' @param page An xml_document from fetch_html()
#' @return Integer GA, or NA if the page names none
page_ga <- function(page) {
  selected <- html_attr(html_element(page, "ul.selectionList.ga li.selected"), "data-ga")
  if (!is.na(selected)) return(as.integer(selected))
  href <- html_attr(html_element(page, "a[href*='BillBook?ga=']"), "href")
  as.integer(str_match(href, "ga=(\\d+)")[, 2])
}

#' Whether a page shows a session other than the one asked for
wrong_session_page <- function(page, ga) {
  shown <- page_ga(page)
  !is.na(shown) && shown != as.integer(ga)
}

#' Rows the declarations page shows before "Click to load all declarations"
DECLARATIONS_PAGE_SIZE <- 50

#' Fetch every declaration row for a bill
#'
#' Replays the request behind the declarations page's "Click to load all
#' declarations" link (`searchDeclarations(true)` in the site's
#' publicLobby.js). The response is bare `<tr class="decRow">` rows in the
#' page table's column order, with no header row.
#' @return The `tr.decRow` nodes
fetch_all_declaration_rows <- function(bill_number, ga, max_tries = 3, timeout = 60) {
  resp <- httr2::request("https://www.legis.iowa.gov/lobbyist/reports/declarations?action=search") |>
    httr2::req_body_form(ga = ga, date = "", personID = "", clientID = "",
                         ba = bill_number, index = 1, loadAll = "true") |>
    httr2::req_timeout(timeout) |>
    httr2::req_retry(max_tries = max_tries, retry_on_failure = TRUE,
                     backoff = \(attempt) 2^attempt) |>
    httr2::req_perform()
  # Bare <tr> elements are dropped by the HTML parser outside a table
  html <- paste0("<table><tbody>", httr2::resp_body_string(resp), "</tbody></table>")
  xml2::read_html(html) |> html_elements("tr.decRow")
}

scrape_lobbyist_declarations <- function(bill_number, ga = CURRENT_GA, max_retries = 3, retry_delay = 2) {

  # Construct URL dynamically
  url <- paste0("https://www.legis.iowa.gov/lobbyist/reports/declarations?ga=", ga, "&ba=", bill_number)

  # fetch_html() retries with backoff (retry_delay is no longer used)
  page <- tryCatch(
    fetch_html(url, max_tries = max_retries),
    error = function(e) {
      stop("Failed to fetch lobbyist declarations after ", max_retries,
           " attempts: ", conditionMessage(e), call. = FALSE)
    }
  )

  if (wrong_session_page(page, ga)) {
    stop("legis.iowa.gov has no ", ga_label(ga), " page yet (it served the ",
         ga_label(page_ga(page)), "'s)", call. = FALSE)
  }

  # Extract all tables
  tables <- page %>% html_elements("table")
  if (length(tables) == 0) stop("No tables found on the page.")

  # Identify the correct table by checking headers
  target_table <- NULL
  for (tbl in tables) {
    headers <- tbl %>% html_elements("th") %>% html_text(trim = TRUE)
    if ("Client" %in% headers && "Declaration" %in% headers) {
      target_table <- tbl
      break
    }
  }

  if (is.null(target_table)) stop("Could not find the declarations table.")

  # One row per lobbyist per client. Rows are read cell by cell rather than
  # with html_table() so the lobbyist's personID link survives; the "no
  # declarations" placeholder is a single colspan row without the decRow class
  headers <- target_table %>% html_elements("th") %>% html_text(trim = TRUE)
  rows <- target_table %>% html_elements("tr.decRow")

  # The page shows only the 50 most recent declarations. A full page means
  # there may be more, so ask for all of them the way the page's "Click to
  # load all declarations" link does (HF 639 in the 91st: 50 shown, 67 in all)
  if (length(rows) >= DECLARATIONS_PAGE_SIZE) {
    all_rows <- fetch_all_declaration_rows(bill_number, ga, max_tries = max_retries)
    if (length(all_rows) < length(rows)) {
      stop("Load-all request returned ", length(all_rows), " rows, fewer than the ",
           length(rows), " on the page.", call. = FALSE)
    }
    rows <- all_rows
  }

  cell <- function(header) {
    i <- match(header, headers)
    map(rows, \(r) html_elements(r, "td")[[i]])
  }
  cell_text <- function(header) map_chr(cell(header), \(td) html_text(td, trim = TRUE))

  tibble(
    bill        = cell_text("Bill"),
    lsb_number  = cell_text("LSB Number"),
    lobbyist    = cell_text("Lobbyist"),
    # personID identifies the lobbyist on legis.iowa.gov (the link also
    # carries ga and session, which aren't part of the ID)
    lobbyist_id = map_chr(cell("Lobbyist"), \(td) {
      href <- td %>% html_element("a") %>% html_attr("href")
      str_match(href, "personID=(\\d+)")[, 2]
    }),
    declaration = cell_text("Declaration"),
    client      = cell_text("Client"),
    # "Last declaration action date" on the source page
    date        = mdy_hm(cell_text("Date")),
    comments    = na_if(cell_text("Comments"), "")
  )
}
