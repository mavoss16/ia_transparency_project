# clean_bill_title(): LegiScan's title boilerplate off, Formerly and
# Effective pulled out for the bill page's meta row.

suppressPackageStartupMessages(source(here::here("R/legislature/ui_helpers.R")))

test_that("the (See …) note and the date notes leave the title", {
  t <- clean_bill_title("A bill for an act relating to school safety, and including effective date provisions.(See HF 189.)")
  expect_equal(t$title, "School safety")
  expect_true(is.na(t$formerly))
  t <- clean_bill_title(paste("A bill for an act relating to health matters. (Formerly HSB 694; See HF 2801.)",
                              "Effective Date: Conditional, 07/01/2026. Applicability date: 07/01/2027."))
  expect_equal(t$title, "Health matters")
  expect_equal(t$formerly, "HSB 694")
  expect_equal(t$effective, "Conditional; July 1, 2026")
})

test_that("effective dates read like the rest of the site", {
  expect_equal(clean_bill_title("A bill for an act relating to X. Effective date: 07/01/2026.")$effective, "July 1, 2026")
  expect_equal(clean_bill_title("A bill for an act relating to X. Effective date: Enactment, 01/01/2027.")$effective,
               "On enactment; January 1, 2027")
  expect_equal(clean_bill_title("A bill for an act relating to X. (Formerly SF 12, SSB 1001.)")$formerly, "SF 12, SSB 1001")
})

test_that("body text that mentions effective dates is kept", {
  t <- clean_bill_title("A bill for an act relating to the effective date of school district reorganizations.")
  expect_equal(t$title, "The effective date of school district reorganizations")
  expect_true(is.na(t$effective))
})
