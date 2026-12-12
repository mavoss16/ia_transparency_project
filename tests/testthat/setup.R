# Loaded once before the test files. The status rules and pills live in the
# legislature domain; tests source them the same way the pipeline does.
library(testthat)

suppressPackageStartupMessages({
  source(here::here("R/legislature/utils.R"))
  source(here::here("R/legislature/ui_helpers.R"))
})

#' Build a bill history from (chamber, action) pairs, in order, the shape
#' get_bill_status_from_history() reads (LegiScan JSON uses "H" / "S").
history <- function(...) {
  rows <- list(...)
  data.frame(
    chamber = vapply(rows, `[[`, character(1), 1),
    action  = vapply(rows, `[[`, character(1), 2)
  )
}
