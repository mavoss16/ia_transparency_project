# check_freshness.R
#
# Stale-data alert for the legislature pipeline. The daily run starts hours
# late, sometimes skips a day (none ran on 2026-12-07), and a frozen session
# commits nothing by design, so a missing commit doesn't by itself signal a
# failure. This check reads what the daily run commits and fails when the
# data stops arriving. .github/workflows/freshness-check.yml runs it daily;
# a failed run makes GitHub email the repository owner.
#
# Two signals:
#   - heartbeat: the last run whose download step succeeded is under
#     MAX_RUN_AGE_HOURS old (pipeline_runs.rds; also catches a run that
#     failed before its commit, since that run's row never reaches main)
#   - data: during the session window, the newest bill action is under
#     MAX_ACTION_AGE_DAYS old (catches a run that "succeeds" but pulls nothing)
# Nothing is checked while CURRENT_GA is frozen.
#
# Usage:
#   source("R/legislature/check_freshness.R")
#   check_freshness()                         # table of results
#   check_freshness(now = as.POSIXct("2027-02-10 12:00", tz = "UTC"))
#   Rscript R/legislature/check_freshness.R   # exit 1 when stale

library(here)
source(here("R/legislature/session.R"))

MAX_RUN_AGE_HOURS <- 48
MAX_ACTION_AGE_DAYS <- 4             # covers a weekend plus a Monday off
SESSION_WINDOW <- c(start = "01-08", end = "05-31")  # month-day; Iowa convenes the 2nd Monday of January

PIPELINE_RUNS_PATH <- here("data/legislature/pipeline_internal/pipeline_runs.rds")

#' Whether a date falls in the usual session window
in_session_window <- function(date) {
  md <- format(as.Date(date), "%m-%d")
  md >= SESSION_WINDOW[["start"]] && md <= SESSION_WINDOW[["end"]]
}

#' Check that the daily pipeline is running and pulling new data
#'
#' @param now Current time (POSIXct, UTC); a parameter so it can be tested
#' @param ga General Assembly to check
#' @param runs Pipeline run records (pipeline_runs.rds)
#' @param history_path The session's derived history CSV
#' @return Data frame: check, ok, detail
check_freshness <- function(now = Sys.time(),
                            ga = CURRENT_GA,
                            runs = readRDS(PIPELINE_RUNS_PATH),
                            history_path = ga_csv("history", ga)) {
  now <- as.POSIXct(now, tz = "UTC")
  row <- function(check, ok, detail = "") data.frame(check = check, ok = ok, detail = detail)

  if (ga_frozen(ga)) {
    return(row(sprintf("%s is frozen; nothing to check", ga_label(ga)), TRUE))
  }

  # Heartbeat: the newest run that pulled from LegiScan
  pulled <- runs[runs$step == "download" & runs$success, ]
  last_pull <- if (nrow(pulled) > 0) max(pulled$run_start) else as.POSIXct(NA)
  run_age <- as.numeric(difftime(now, last_pull, units = "hours"))
  out <- row(
    sprintf("daily run: last successful pull within %d hours", MAX_RUN_AGE_HOURS),
    !is.na(run_age) && run_age <= MAX_RUN_AGE_HOURS,
    if (is.na(run_age)) "no successful pull on record"
    else sprintf("last successful pull %s UTC, %.0f hours ago",
                 format(last_pull, "%Y-%m-%d %H:%M", tz = "UTC"), run_age)
  )

  # Data: the newest action, only while the Legislature usually meets
  if (in_session_window(now)) {
    history <- utils::read.csv(history_path, colClasses = c(date = "Date"))
    newest <- max(history$date, na.rm = TRUE)
    action_age <- as.numeric(as.Date(now) - newest)
    out <- rbind(out, row(
      sprintf("session data: newest bill action within %d days", MAX_ACTION_AGE_DAYS),
      is.finite(action_age) && action_age <= MAX_ACTION_AGE_DAYS,
      sprintf("newest action %s, %d day(s) ago", format(newest), as.integer(action_age))
    ))
  } else {
    out <- rbind(out, row("session data: outside the session window, not checked", TRUE))
  }
  out
}

if (sys.nframe() == 0) {
  results <- check_freshness()
  for (i in seq_len(nrow(results))) {
    cat(sprintf("[%s] %s%s\n", if (results$ok[i]) "ok" else "STALE", results$check[i],
                if (nzchar(results$detail[i])) paste0(" - ", results$detail[i]) else ""))
  }
  if (!all(results$ok)) {
    cat(sprintf("::error::Legislature data is stale: %s\n",
                paste(results$detail[!results$ok], collapse = "; ")))
    quit(status = 1L, save = "no")
  }
}
