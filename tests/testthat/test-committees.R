# Committee referrals (01c's referrals.csv) and the committee page list that
# the committee index, committee pages and bill pages share.

suppressPackageStartupMessages({
  source(here::here("R/legislature/01c_generate_csvs.R"))
})

test_that("referrals keep every committee a bill went to, in order", {
  b <- list(bill_id = 10L, referrals = data.frame(
    date = c("2027-01-12", "2027-02-20"), committee_id = c(1455L, 2002L),
    chamber = c("H", "S"), chamber_id = c(39L, 40L), name = c("Education", "Education")))
  r <- extract_referrals(b)
  expect_equal(r$committee_id, c(1455L, 2002L))
  expect_equal(r$chamber, c("House", "Senate"))
  expect_null(extract_referrals(list(bill_id = 11L, referrals = list())))
})

test_that("a session with no referrals writes a header-only file that reads typed", {
  path <- file.path(withr::local_tempdir(), "referrals.csv")
  write_csv(EMPTY_REFERRALS, path)
  r <- read_csv(path, show_col_types = FALSE, col_types = DERIVED_COL_TYPES$referrals)
  expect_equal(nrow(r), 0)
  expect_type(r$committee_id, "double")
  expect_s3_class(r$date, "Date")
})

test_that("committee_pages lists committees only, with page filenames", {
  people <- tibble(
    people_id = c(1, 7085, 7099), name = c("Pat Doe", "Agriculture", "Ways And Means"),
    first_name = c("Pat", NA, ""), last_name = c("Doe", NA, ""),
    role = c("Rep", "Rep", "Sen"), committee_id = c(0, 1450, 1470))
  cp <- committee_pages(people)
  expect_equal(cp$people_id, c(7085, 7099))
  expect_equal(cp$chamber, c("House", "Senate"))
  expect_equal(cp$display_name, c("Agriculture", "Ways and Means"))
  expect_equal(cp$filename, c("house-agriculture-7085", "senate-ways-and-means-7099"))
})

test_that("a committee vote counts only when the bill was referred to that committee", {
  rollcalls <- tibble(
    roll_call_id = 1:4, bill_id = c(10, 11, 12, 13),
    description = c("House Committee On Agriculture Report", "House Committee On Agriculture Report",
                    "Senate Ways And Means Report", "Senate Ways & Means Report"))
  # bill 11's vote is labelled Agriculture but the bill went only to Ways and Means
  expect_equal(committee_rollcalls(rollcalls, "Agriculture", "Rep", c(10, 12))$roll_call_id, 1L)
  # "&" and "And" match either way
  expect_equal(committee_rollcalls(rollcalls, "Ways & Means", "Sen", c(12, 13))$roll_call_id, 3:4)
  expect_equal(nrow(committee_rollcalls(rollcalls, "Agriculture", "Rep", numeric())), 0)
})

test_that("committee names read the same in both chambers", {
  expect_equal(committee_display_name(c("Ways And Means", "Ways & Means", "Health And Human Services", "Agriculture")),
               c("Ways and Means", "Ways and Means", "Health and Human Services", "Agriculture"))
  expect_equal(committee_full_name(c("Ways & Means", "Administrative Rules Review Committee"), c("Sen", "Rep")),
               c("Senate Ways and Means", "House Administrative Rules Review Committee"))
})
