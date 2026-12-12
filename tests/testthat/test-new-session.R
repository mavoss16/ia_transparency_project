# A new General Assembly's first days: no roll calls yet, and legis.iowa.gov
# listing related bills LegiScan doesn't have. Found in the 92nd GA dry run
# (notes/legislature/2026-12-12_92nd-switch-runbook.md).

suppressPackageStartupMessages({
  source(here::here("R/legislature/01c_generate_csvs.R"))
  source(here::here("R/legislature/02a_vote_analysis_functions.R"))
  source(here::here("R/legislature/03_bill_relationships.R"))
})

test_that("header-only vote CSVs read with numeric ids and join", {
  dir <- withr::local_tempdir()
  write_csv(EMPTY_ROLLCALLS |> mutate(date_source = character()), file.path(dir, "rollcalls.csv"))
  write_csv(EMPTY_VOTES, file.path(dir, "votes.csv"))

  rollcalls <- read_csv(file.path(dir, "rollcalls.csv"), show_col_types = FALSE,
                        col_types = DERIVED_COL_TYPES$rollcalls)
  votes <- load_votes_data(file.path(dir, "votes.csv"))
  expect_type(votes$people_id, "double")
  expect_type(rollcalls$roll_call_id, "double")
  expect_s3_class(rollcalls$date, "Date")

  people <- tibble(people_id = c(1, 2), party = c("D", "R"))
  joined <- votes |> left_join(rollcalls, by = "roll_call_id") |> inner_join(people, by = "people_id")
  expect_equal(nrow(joined), 0)
})

test_that("an empty vote folder gives typed roll call metadata", {
  rc <- load_roll_call_metadata(withr::local_tempdir())
  expect_equal(nrow(rc), 0)
  expect_s3_class(rc$vote_date, "Date")
  expect_true(all(c("roll_call_id", "bill_id", "vote_desc", "chamber") %in% names(rc)))
})

test_that("bill groups ignore related bills LegiScan doesn't have yet", {
  json_dir <- withr::local_tempdir()
  for (bn in c("HF1", "HF2", "HF3")) {
    jsonlite::write_json(
      list(bill = list(history = list(list(date = "2027-01-12", chamber = "H",
                                           action = "Introduced, referred to Education.")))),
      file.path(json_dir, paste0(bn, ".json")), auto_unbox = TRUE)
  }
  edges_path <- file.path(withr::local_tempdir(), "relationship_edges.rds")
  saveRDS(tibble(from_bill = c("HF1", "HF1", "HF3"), to_bill = c("HF2", "HF999", "SSB1"),
                 scraped_date = as.Date("2027-01-13")), edges_path)

  groups <- suppressMessages(build_bill_groups(edges_path, json_dir, ga = 99))
  expect_setequal(groups$bill, c("HF1", "HF2", "HF3"))
  expect_equal(groups$group_size[groups$bill == "HF1"], 2)
  expect_equal(groups$group_members[groups$bill == "HF1"][[1]], c("HF1", "HF2"))
  expect_equal(groups$group_size[groups$bill == "HF3"], 1)
  # every group's size matches its rows (the validation gate's check)
  sizes <- count(groups, bill_group_id) |> left_join(distinct(groups, bill_group_id, group_size), by = "bill_group_id")
  expect_true(all(sizes$n == sizes$group_size))
})
