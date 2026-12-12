# validate.R
#
# Validation gate for the legislature pipeline. run_pipeline() runs it after
# the data steps and before render: if any check fails, render is skipped and
# the daily workflow commits nothing (it looks for VALIDATION_FAILED_FILE).
# Before this gate, a failed or half-finished step still rendered and
# committed, because steps continue past errors and the commit runs
# `if: always()`.
#
# Usage:
#   source("R/legislature/validate.R")
#   validate_legislature_data()          # current session; stops on failure
#   validate_legislature_data(ga = 90L)
#   check_legislature_data()             # the check table, without stopping
#
# Row counts are compared with the last run that passed, recorded per session
# in pipeline_internal/validation_counts.csv. Within a session the source
# data only grows, so a count falling by more than MAX_COUNT_DROP is treated
# as a broken download or step, not a real change.

library(dplyr)
library(readr)
library(here)

source(here("R/legislature/utils.R"))

VALIDATION_FAILED_FILE <- here("logs/legislature/VALIDATION_FAILED")
MAX_COUNT_DROP <- 0.02  # fail if a row count falls more than 2% below the last passing run
GOVERNOR_DAYS <- 30     # the Governor has 30 days after adjournment (3 during session)
VOTE_VALUES <- c("Yea", "Nay", "NV", "Absent")

#' One check's result row. A "fail" check blocks render and the commit; a
#' "warn" check is only logged, for gaps that leave a page incomplete but not
#' wrong.
check <- function(name, ok, detail = "", severity = "fail") {
  tibble(check = name, ok = isTRUE(ok), severity = severity,
         detail = if (isTRUE(ok)) "" else detail)
}

n_dup <- function(df, cols) sum(duplicated(df[cols]))
n_na <- function(df, cols) sum(!stats::complete.cases(df[cols]))
show <- function(x, n = 5) paste(utils::head(unique(x), n), collapse = ", ")

#' Run every check on a session's pipeline outputs
#'
#' @param ga General Assembly number
#' @return Tibble with one row per check (check, ok, detail) and a `counts`
#'   attribute holding this run's row counts
check_legislature_data <- function(ga = CURRENT_GA) {
  paths <- ga_paths(ga)
  read <- \(name) read_ga_csv(name, ga)

  bills     <- read("bills")
  people    <- read("people")
  rollcalls <- read("rollcalls")
  votes     <- read("votes")
  sponsors  <- read("sponsors")
  history   <- read("history")
  referrals <- read("referrals")
  groups    <- read_rds(file.path(paths$bills, "groups.rds"))
  actions   <- read_rds(file.path(paths$bills, "bill_actions.rds"))
  stats     <- read_rds(file.path(paths$votes, "legislator_stats.rds"))
  json_bills <- sub("\\.json$", "", list.files(paths$bill_json, pattern = "\\.json$"))

  statuses <- names(STATUS_LEVELS)

  results <- bind_rows(
    # --- LegiScan-derived CSVs ---
    check("bills: bill_id and bill_number unique and present",
          n_dup(bills, "bill_id") == 0 && n_dup(bills, "bill_number") == 0 &&
            n_na(bills, c("bill_id", "bill_number")) == 0,
          sprintf("%d duplicate ids, %d duplicate numbers, %d missing",
                  n_dup(bills, "bill_id"), n_dup(bills, "bill_number"),
                  n_na(bills, c("bill_id", "bill_number")))),
    check("bills: one row per bill JSON file",
          setequal(bills$bill_number, json_bills),
          sprintf("%d in bills.csv only (%s); %d JSON only (%s)",
                  length(setdiff(bills$bill_number, json_bills)), show(setdiff(bills$bill_number, json_bills)),
                  length(setdiff(json_bills, bills$bill_number)), show(setdiff(json_bills, bills$bill_number)))),
    check("people: people_id unique and present",
          n_dup(people, "people_id") == 0 && n_na(people, "people_id") == 0,
          sprintf("%d duplicates, %d missing", n_dup(people, "people_id"), n_na(people, "people_id"))),
    check("rollcalls: roll_call_id unique; every roll call dated",
          n_dup(rollcalls, "roll_call_id") == 0 && n_na(rollcalls, c("roll_call_id", "bill_id", "date")) == 0,
          sprintf("%d duplicates, %d with a missing id, bill or date",
                  n_dup(rollcalls, "roll_call_id"), n_na(rollcalls, c("roll_call_id", "bill_id", "date")))),
    check("rollcalls: every roll call belongs to a known bill",
          all(rollcalls$bill_id %in% bills$bill_id),
          sprintf("unknown bill_id: %s", show(setdiff(rollcalls$bill_id, bills$bill_id)))),
    check("votes: one vote per member per roll call",
          n_dup(votes, c("roll_call_id", "people_id")) == 0,
          sprintf("%d duplicate (roll_call_id, people_id) pairs", n_dup(votes, c("roll_call_id", "people_id")))),
    check("votes: roll calls and members are known",
          all(votes$roll_call_id %in% rollcalls$roll_call_id) && all(votes$people_id %in% people$people_id),
          sprintf("unknown roll_call_id: %s; unknown people_id: %s",
                  show(setdiff(votes$roll_call_id, rollcalls$roll_call_id)),
                  show(setdiff(votes$people_id, people$people_id)))),
    check("votes: every vote is Yea, Nay, NV or Absent",
          all(votes$vote_desc %in% VOTE_VALUES),
          sprintf("unexpected values: %s", show(setdiff(votes$vote_desc, VOTE_VALUES)))),
    check("sponsors: every sponsored bill is known",
          all(sponsors$bill_id %in% bills$bill_id),
          sprintf("unknown bill_id: %s", show(setdiff(sponsors$bill_id, bills$bill_id)))),
    # A warning: a sponsor with no people record shows no name. 01 syncs the
    # session's people list since 2026-12-12, which fixed the 91st's two
    # (House Administrative Rules Review Committee, 13763; Government
    # Oversight, 7092)
    check("sponsors: every sponsor has a people record",
          all(sponsors$people_id %in% people$people_id),
          sprintf("people_id without a record: %s (bills %s)",
                  show(setdiff(sponsors$people_id, people$people_id)),
                  show(bills$bill_number[bills$bill_id %in%
                         sponsors$bill_id[!sponsors$people_id %in% people$people_id]], 10)),
          severity = "warn"),
    check("referrals: every referral tied to a known bill and dated",
          all(referrals$bill_id %in% bills$bill_id) && n_na(referrals, c("bill_id", "committee_id", "date")) == 0,
          sprintf("unknown bill_id: %s; %d rows with a missing bill, committee or date",
                  show(setdiff(referrals$bill_id, bills$bill_id)),
                  n_na(referrals, c("bill_id", "committee_id", "date")))),
    # A warning: the bill page leaves such a committee unlinked, and the
    # committee index leaves it out (it has no people record, so no page)
    check("referrals: every committee referred to has a page",
          all(referrals$committee_id %in% people$committee_id),
          sprintf("committee_id without a people record: %s",
                  show(setdiff(referrals$committee_id, people$committee_id))),
          severity = "warn"),
    check("history: every action dated and tied to a known bill",
          n_na(history, c("bill_id", "date", "action")) == 0 && all(history$bill_id %in% bills$bill_id),
          sprintf("%d rows with a missing bill, date or action; unknown bill_id: %s",
                  n_na(history, c("bill_id", "date", "action")), show(setdiff(history$bill_id, bills$bill_id)))),

    # --- Bill groups (03) ---
    check("groups: one row per bill, covering every bill",
          n_dup(groups, "bill") == 0 && setequal(groups$bill, bills$bill_number),
          sprintf("%d duplicates; %d bills missing (%s); %d extra (%s)", n_dup(groups, "bill"),
                  length(setdiff(bills$bill_number, groups$bill)), show(setdiff(bills$bill_number, groups$bill)),
                  length(setdiff(groups$bill, bills$bill_number)), show(setdiff(groups$bill, bills$bill_number)))),
    check("groups: every status and group status is on the status scale",
          all(groups$status %in% statuses) && all(groups$group_status %in% statuses),
          sprintf("unknown: %s", show(setdiff(c(groups$status, groups$group_status), statuses)))),
    check("groups: status_level matches status",
          all(unname(STATUS_LEVELS[groups$status]) == groups$status_level),
          sprintf("%d mismatches", sum(unname(STATUS_LEVELS[groups$status]) != groups$status_level, na.rm = TRUE))),
    check("groups: group ids, sizes and leads present and consistent",
          n_na(groups, c("bill_group_id", "group_size", "group_status")) == 0 &&
            all(groups |> count(bill_group_id) |> left_join(distinct(groups, bill_group_id, group_size),
                                                            by = "bill_group_id") |>
                  mutate(ok = n == group_size) |> pull(ok)),
          "a group's size doesn't match its number of bills, or a group field is missing"),
    check("groups: a group's status is at least each member's",
          all(STATUS_LEVELS[groups$group_status] >= groups$status_level),
          sprintf("%d bills ahead of their group", sum(STATUS_LEVELS[groups$group_status] < groups$status_level))),
    # A warning: past the Governor's deadline a bill was signed, vetoed or
    # pocket-vetoed, so a bill still waiting means the source is missing the
    # action. LegiScan never recorded HF 2801's signing (91st; signed
    # 2026-10-02, H.J. 1197) and its change_hash didn't move, so a re-pull
    # won't fix it: check the bill on legis.iowa.gov.
    check_governor_waits(groups, bills, history),
    check_history_overrides(ga, json_bills, paths),

    # --- Weekly activity actions (06) ---
    check("bill_actions: one row per history action, all dated",
          nrow(actions) == nrow(history) && n_na(actions, c("bill", "date", "week_start")) == 0,
          sprintf("%d actions vs %d history rows; %d with a missing bill or date",
                  nrow(actions), nrow(history), n_na(actions, c("bill", "date", "week_start")))),
    check("bill_actions: every bill is known",
          all(actions$bill %in% bills$bill_number),
          sprintf("unknown: %s", show(setdiff(actions$bill, bills$bill_number)))),

    # --- Vote analysis (02) ---
    check("legislator_stats: one row per member, rates between 0 and 1",
          n_dup(stats, "people_id") == 0 &&
            all(between(stats$participation_rate, 0, 1) | is.na(stats$participation_rate)) &&
            all(between(stats$with_party_pct, 0, 1) | is.na(stats$with_party_pct)),
          "duplicate members or a rate outside 0-1")
  )

  counts <- c(bills = nrow(bills), people = nrow(people), rollcalls = nrow(rollcalls),
              votes = nrow(votes), sponsors = nrow(sponsors), history = nrow(history),
              referrals = nrow(referrals),
              groups = nrow(groups), bill_actions = nrow(actions))
  results <- bind_rows(results, check_counts(counts, ga))
  attr(results, "counts") <- counts
  results
}

#' Bills sent to the Governor more than GOVERNOR_DAYS ago with no action
#' @return A warning check row
check_governor_waits <- function(groups, bills, history) {
  waiting <- groups |>
    filter(status == "Passed both chambers", grepl("^(HF|SF)\\d", bill)) |>
    pull(bill)
  sent <- history |>
    filter(grepl("sent to Governor", action, ignore.case = TRUE)) |>
    inner_join(select(bills, bill_id, bill_number), by = "bill_id") |>
    filter(bill_number %in% waiting, !is.na(date)) |>
    transmute(bill_number, sent = as.Date(date)) |>
    slice_max(sent, by = bill_number, with_ties = FALSE) |>
    filter(Sys.Date() - sent > GOVERNOR_DAYS)
  check(sprintf("governor: no bill waiting more than %d days for a signature or veto", GOVERNOR_DAYS),
        nrow(sent) == 0,
        sprintf("%s (sent %s); LegiScan is probably missing the action: check legis.iowa.gov",
                paste(sent$bill_number, collapse = ", "), paste(format(sent$sent), collapse = ", ")),
        severity = "warn")
}

#' Hand-kept history overrides still point at real bills and aren't yet in
#' LegiScan's record (add_history_overrides() skips those, but the row should go)
#' @return A warning check row
check_history_overrides <- function(ga, json_bills, paths) {
  extra <- history_overrides(ga)
  missing <- setdiff(extra$bill, json_bills)
  caught_up <- extra$bill[vapply(seq_len(nrow(extra)), function(i) {
    if (extra$bill[i] %in% missing) return(FALSE)
    h <- jsonlite::fromJSON(file.path(paths$bill_json, paste0(extra$bill[i], ".json")))$bill$history
    is.data.frame(h) && any(h$date == extra$date[i] & str_squish(h$action) == str_squish(extra$action[i]))
  }, logical(1))]
  check("overrides: every history override is for a known bill and still missing from LegiScan",
        length(missing) == 0 && length(caught_up) == 0,
        paste(c(if (length(missing)) paste("no such bill:", paste(missing, collapse = ", ")),
                if (length(caught_up)) paste("LegiScan has it now, remove the row:", paste(caught_up, collapse = ", "))),
              collapse = "; "),
        severity = "warn")
}

#' Compare row counts with the last passing run
#' @return Check rows, one per file whose count fell too far
check_counts <- function(counts, ga = CURRENT_GA) {
  previous <- read_validation_counts(ga)
  if (is.null(previous)) {
    return(check("row counts: no earlier passing run to compare", TRUE))
  }
  cmp <- tibble(file = names(counts), now = unname(counts)) |>
    inner_join(previous, by = "file") |>
    mutate(ok = now >= floor(before * (1 - MAX_COUNT_DROP)))
  bad <- filter(cmp, !ok)
  check(sprintf("row counts: none fell more than %.0f%% since %s", 100 * MAX_COUNT_DROP, previous$validated_at[1]),
        nrow(bad) == 0,
        paste(sprintf("%s %s -> %s", bad$file, format(bad$before, big.mark = ","),
                      format(bad$now, big.mark = ",")), collapse = "; "))
}

validation_counts_path <- function(ga = CURRENT_GA) {
  file.path(ga_paths(ga)$internal, "validation_counts.csv")
}

read_validation_counts <- function(ga = CURRENT_GA) {
  path <- validation_counts_path(ga)
  if (!file.exists(path)) return(NULL)
  read_csv(path, show_col_types = FALSE, col_types = cols(file = "c", before = "d", validated_at = "c"))
}

write_validation_counts <- function(counts, ga = CURRENT_GA) {
  path <- validation_counts_path(ga)
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  write_csv(tibble(file = names(counts), before = unname(counts),
                   validated_at = format(Sys.time(), "%Y-%m-%d", tz = "UTC")), path)
}

#' Validate a session's pipeline outputs, or stop
#'
#' On success, records this run's row counts as the new baseline and clears
#' VALIDATION_FAILED_FILE; on failure, writes that file (the daily workflow
#' skips its commit when it exists) and stops with the failed checks.
#'
#' @param ga General Assembly number
#' @return The check table, invisibly
validate_legislature_data <- function(ga = CURRENT_GA) {
  results <- tryCatch(
    check_legislature_data(ga),
    error = function(e) check("validation: read every output", FALSE, conditionMessage(e))
  )
  failed <- filter(results, !ok, severity == "fail")

  for (i in seq_len(nrow(results))) {
    label <- if (results$ok[i]) "ok" else if (results$severity[i] == "warn") "WARN" else "FAIL"
    message(sprintf("  [%s] %s%s", label, results$check[i],
                    if (results$ok[i]) "" else paste0(" - ", results$detail[i])))
  }

  dir.create(dirname(VALIDATION_FAILED_FILE), recursive = TRUE, showWarnings = FALSE)
  if (nrow(failed) > 0) {
    writeLines(sprintf("%s: %s", failed$check, failed$detail), VALIDATION_FAILED_FILE)
    stop(sprintf("Validation failed (%d of %d checks): %s", nrow(failed), nrow(results),
                 paste(failed$check, collapse = "; ")), call. = FALSE)
  }

  if (file.exists(VALIDATION_FAILED_FILE)) file.remove(VALIDATION_FAILED_FILE)
  write_validation_counts(attr(results, "counts"), ga)
  n_warn <- sum(!results$ok)
  message(sprintf("  Validation passed: %d checks%s", nrow(results),
                  if (n_warn > 0) sprintf(", %d warning(s)", n_warn) else ""))
  invisible(results)
}
