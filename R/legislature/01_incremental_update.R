# 01_incremental_update.R
#
# Incremental JSON update using getMasterListRaw -> getBill strategy.
# Compares each bill's change_hash against the locally stored JSON, then fetches
# only the bills that have changed or are new. Also picks up any missing roll
# call or person JSON files referenced by updated bills.
#
# Intended to be run daily; use 01_download_legiscan_data.R for the initial
# (or weekly) bulk load so the CSV files stay current.
#
# Usage:
#   source("R/legislature/01_incremental_update.R")
#   incremental_update()

library(httr2)
library(jsonlite)
library(here)

source(here("R/legislature/session.R"))

# =============================================================================
# Helpers
# =============================================================================

#' Make a single LegiScan API call and return the parsed JSON body
#' Uses httr2's built-in retry with exponential backoff.
legiscan_get <- function(base_url, ...) {
  request(base_url) |>
    req_url_query(...) |>
    req_retry(max_tries = 3, backoff = \(i) 2 ^ i) |>
    req_perform() |>
    resp_body_json()
}

#' Bring the session's people records up to date with getSessionPeople
#'
#' One call returns everyone LegiScan has for the session: members, committees
#' (committee_sponsor = 1, which committee pages are built from) and each
#' record's person_hash. Writes any record that is missing or whose hash
#' changed. Without it a new session would start with only the people named as
#' bill sponsors, so members who hadn't sponsored anything yet, and every
#' committee, would have no record (the 91st began from the bulk dataset,
#' which has them all).
#' @return Number of person records written
sync_session_people <- function(base_url, session_id, people_dir) {
  resp <- tryCatch(
    legiscan_get(base_url, op = "getSessionPeople", id = session_id),
    error = function(e) {
      message("  [WARN] getSessionPeople failed: ", conditionMessage(e))
      NULL
    }
  )
  if (is.null(resp) || !identical(resp$status, "OK")) return(0L)

  local_files <- list.files(people_dir, pattern = "\\.json$", full.names = TRUE)
  local_hash <- vapply(local_files, \(f) {
    tryCatch(read_json(f)$person$person_hash %||% "", error = \(e) "")
  }, character(1))
  names(local_hash) <- tools::file_path_sans_ext(basename(local_files))

  n <- 0L
  for (person in resp$sessionpeople$people) {
    pid <- as.character(person$people_id)
    if (identical(unname(local_hash[pid]), person$person_hash)) next
    write_json(list(person = person), file.path(people_dir, paste0(pid, ".json")),
               auto_unbox = TRUE, pretty = FALSE)
    n <- n + 1L
  }
  message(sprintf("  Session people: %d listed, %d record(s) new or changed.",
                  length(resp$sessionpeople$people), n))
  n
}

# Path to a session's bill hash cache (bill_number -> change_hash). Bill
# numbers restart each General Assembly, so each session keeps its own.
hash_cache_path <- function(ga = CURRENT_GA) {
  file.path(ga_paths(ga)$internal, "bill_hash_cache.rds")
}

#' Build a named list of bill_number -> change_hash from local bill JSON files.
#' Fallback used when no cache exists yet.
build_local_bill_index <- function(bill_dir) {
  files <- list.files(bill_dir, pattern = "\\.json$", full.names = TRUE)
  if (length(files) == 0L) return(list())

  results <- lapply(files, function(f) {
    tryCatch({
      d <- read_json(f, simplifyVector = FALSE)
      list(bill_number = d$bill$bill_number,
           change_hash = d$bill$change_hash)
    }, error = function(e) NULL)
  })
  results <- Filter(Negate(is.null), results)

  setNames(
    lapply(results, `[[`, "change_hash"),
    sapply(results, `[[`, "bill_number")
  )
}

#' Load the hash cache, falling back to reading all local bill JSONs if needed.
#' @param bill_dir Directory containing local bill JSON files
#' @param force    If TRUE, ignore any existing cache and rebuild from JSONs
#' @param path     Cache file (hash_cache_path() for the session)
#' @return Named list: bill_number -> change_hash
load_hash_cache <- function(bill_dir, force = FALSE, path = hash_cache_path()) {
  if (!force && file.exists(path)) {
    message("  Loading hash cache from disk...")
    return(readRDS(path))
  }
  message("  No cache found (or force = TRUE). Building index from local bill JSONs...")
  build_local_bill_index(bill_dir)
}

#' Persist the in-memory hash cache to disk
save_hash_cache <- function(cache, path = hash_cache_path()) {
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  saveRDS(cache, path)
  message(sprintf("  Hash cache saved (%d entries).", length(cache)))
}

# =============================================================================
# Main
# =============================================================================

#' Incrementally update bill JSON files for sessions that have changed
#'
#' @param ga        General Assembly to update (default: CURRENT_GA)
#' @param session_id LegiScan session ID (default: looked up for `ga`)
#' @param state     State abbreviation, used only in log messages (default: "IA")
#' @param pause_secs Seconds to sleep between API calls to stay within rate limits
#' @param force     If TRUE, rebuild the hash index from local JSONs instead of
#'   using the cache. Use this if bill JSON files have been manually modified or
#'   replaced outside of this script (e.g. after a bulk re-download).
#' @return Invisible list: bills_checked, bills_updated, votes_fetched, people_fetched
incremental_update <- function(
    ga          = CURRENT_GA,
    session_id  = legiscan_session_id(ga),
    state       = "IA",
    pause_secs  = 0.5,
    force       = FALSE
) {
  if (ga_frozen(ga)) {
    stop("The ", ga_label(ga), " is frozen (FROZEN_GAS in session.R); ",
         "remove it there to pull updates again.")
  }

  api_key <- Sys.getenv("LEGISCAN_API_KEY")
  if (nchar(api_key) == 0L) stop("LEGISCAN_API_KEY environment variable is not set.")

  base_url   <- paste0("https://api.legiscan.com?key=", api_key)
  paths      <- ga_paths(ga)
  bill_dir   <- paths$bill_json
  vote_dir   <- paths$vote_json
  people_dir <- paths$people_json
  cache_path <- hash_cache_path(ga)

  # --------------------------------------------------------------------------
  # 1. Fetch master list
  # --------------------------------------------------------------------------
  message(sprintf("Fetching master list for session %d (%s)...", session_id, state))

  master_resp <- tryCatch(
    legiscan_get(base_url, op = "getMasterListRaw", id = session_id),
    error = function(e) stop("getMasterListRaw failed: ", conditionMessage(e))
  )

  if (!identical(master_resp$status, "OK")) {
    stop("getMasterListRaw returned unexpected status: ", master_resp$status)
  }

  # masterlist is a named list; "session" is metadata, not a bill
  master_list <- master_resp$masterlist
  master_list$session <- NULL

  message(sprintf("  Master list: %d bills.", length(master_list)))

  # A new session's first run creates its folders (no bulk download needed)
  for (d in c(bill_dir, vote_dir, people_dir)) dir.create(d, recursive = TRUE, showWarnings = FALSE)
  n_session_people <- sync_session_people(base_url, session_id, people_dir)

  # --------------------------------------------------------------------------
  # 2. Diff against hash cache (or local JSON files if no cache exists)
  # --------------------------------------------------------------------------
  local_index <- load_hash_cache(bill_dir, force = force, path = cache_path)

  to_update <- Filter(function(entry) {
    # Master list may return numbers like "HF 117"; normalize to match filenames
    bill_number <- gsub(" ", "", entry$number)
    local_hash  <- local_index[[bill_number]]
    is.null(local_hash) || !identical(local_hash, entry$change_hash)
  }, master_list)

  message(sprintf("  %d bill(s) to update.", length(to_update)))

  if (length(to_update) == 0L) {
    message("Nothing to update.")
    save_hash_cache(local_index, cache_path)
    return(invisible(list(
      bills_checked  = length(master_list),
      bills_updated  = 0L,
      votes_fetched  = 0L,
      people_fetched = n_session_people
    )))
  }

  # Track what we already have locally so we don't re-fetch
  existing_votes  <- tools::file_path_sans_ext(list.files(vote_dir,   pattern = "\\.json$"))
  existing_people <- tools::file_path_sans_ext(list.files(people_dir, pattern = "\\.json$"))

  n_bills  <- 0L
  n_votes  <- 0L
  n_people <- n_session_people

  # --------------------------------------------------------------------------
  # 3. Fetch each changed bill
  # --------------------------------------------------------------------------
  for (i in seq_along(to_update)) {
    entry   <- to_update[[i]]
    bill_id <- entry$bill_id

    Sys.sleep(pause_secs)

    bill_resp <- tryCatch(
      legiscan_get(base_url, op = "getBill", id = bill_id),
      error = function(e) {
        message(sprintf("  [WARN] getBill failed for bill_id %d: %s", bill_id, conditionMessage(e)))
        NULL
      }
    )

    if (is.null(bill_resp) || !identical(bill_resp$status, "OK")) next

    bill        <- bill_resp$bill
    bill_number <- bill$bill_number  # e.g. "HF117"

    # Save bill JSON — strip the API status wrapper to match bulk download format
    bill_file <- file.path(bill_dir, paste0(bill_number, ".json"))
    write_json(list(bill = bill), bill_file, auto_unbox = TRUE, pretty = FALSE)
    local_index[[bill_number]] <- bill$change_hash  # keep cache in sync
    n_bills <- n_bills + 1L

    message(sprintf("  [%d/%d] Updated %s", i, length(to_update), bill_number))

    # ---- Fetch any roll calls not already stored locally ----
    for (vote_entry in bill$votes) {
      rc_id <- as.character(vote_entry$roll_call_id)
      if (rc_id %in% existing_votes) next

      Sys.sleep(pause_secs)

      rc_resp <- tryCatch(
        legiscan_get(base_url, op = "getRollCall", id = vote_entry$roll_call_id),
        error = function(e) {
          message(sprintf("    [WARN] getRollCall failed for %s: %s", rc_id, conditionMessage(e)))
          NULL
        }
      )

      if (is.null(rc_resp) || !identical(rc_resp$status, "OK")) next

      write_json(
        list(roll_call = rc_resp$roll_call),
        file.path(vote_dir, paste0(rc_id, ".json")),
        auto_unbox = TRUE, pretty = FALSE
      )
      existing_votes <- c(existing_votes, rc_id)
      n_votes <- n_votes + 1L
    }

    # ---- Fetch any sponsors not already stored locally ----
    # Skip committee_sponsor entries — they are committees, not individual people
    for (sponsor in bill$sponsors) {
      if (isTRUE(sponsor$committee_sponsor == 1L)) next

      pid <- as.character(sponsor$people_id)
      if (pid %in% existing_people) next

      Sys.sleep(pause_secs)

      person_resp <- tryCatch(
        legiscan_get(base_url, op = "getPerson", id = sponsor$people_id),
        error = function(e) {
          message(sprintf("    [WARN] getPerson failed for people_id %s: %s", pid, conditionMessage(e)))
          NULL
        }
      )

      if (is.null(person_resp) || !identical(person_resp$status, "OK")) next

      write_json(
        list(person = person_resp$person),
        file.path(people_dir, paste0(pid, ".json")),
        auto_unbox = TRUE, pretty = FALSE
      )
      existing_people <- c(existing_people, pid)
      n_people <- n_people + 1L
    }
  }

  message(sprintf(
    "\nDone. %d bill(s) updated, %d new roll call(s), %d new person record(s).",
    n_bills, n_votes, n_people
  ))

  save_hash_cache(local_index, cache_path)

  invisible(list(
    bills_checked  = length(master_list),
    bills_updated  = n_bills,
    votes_fetched  = n_votes,
    people_fetched = n_people
  ))
}
