# add_history_overrides(): actions LegiScan never recorded, kept by hand in
# data/legislature/history_overrides.csv

with_overrides <- function(rows, code) {
  old <- .history_overrides_cache[["99"]]
  assign("99", rows, envir = .history_overrides_cache)
  on.exit(if (is.null(old)) rm("99", envir = .history_overrides_cache) else assign("99", old, envir = .history_overrides_cache))
  force(code)
}

hf2801_raw <- data.frame(
  date = c("2026-10-02", "2026-10-02"),
  action = c("Passed House, yeas 75, nays 17. H.J. 1192.",
             "Reported correctly enrolled, signed by Speaker and President, and sent to Governor. H.J. 1196."),
  chamber = c("H", "H"), importance = c(1L, 0L)
)
signed <- data.frame(bill = "HF2801", date = "2026-10-02", chamber = "H",
                     action = "Signed by Governor. H.J. 1197.", source = "", note = "")

test_that("an override is appended and changes the status", {
  with_overrides(signed, {
    h <- add_history_overrides(hf2801_raw, "HF2801", ga = 99)
    expect_equal(nrow(h), 3)
    expect_equal(tail(h$action, 1), "Signed by Governor. H.J. 1197.")
    expect_true(is.na(tail(h$importance, 1)))
    expect_equal(get_bill_status_from_history(h, "HF2801"), "Signed by Governor")
  })
})

test_that("other bills and other sessions are untouched", {
  with_overrides(signed, {
    expect_identical(add_history_overrides(hf2801_raw, "HF1", ga = 99), hf2801_raw)
  })
  expect_identical(add_history_overrides(hf2801_raw, "HF2801", ga = 98), hf2801_raw)
})

test_that("LegiScan's order is kept when its dates run backwards", {
  misdated <- hf2801_raw[c(1, 1, 2), ]
  misdated$date[2] <- "2026-10-05"
  misdated$action[2] <- "Read first time, attached to SF 2508. S.J. 1044."
  with_overrides(signed, {
    h <- add_history_overrides(misdated, "HF2801", ga = 99)
    expect_equal(h$action[1:3], misdated$action)
    expect_equal(h$action[4], "Signed by Governor. H.J. 1197.")
  })
})

test_that("an override LegiScan has since recorded isn't added twice", {
  caught_up <- rbind(hf2801_raw, data.frame(date = "2026-10-02", action = "Signed by Governor.  H.J. 1197.",
                                            chamber = "H", importance = 0L))
  with_overrides(signed, {
    expect_equal(nrow(add_history_overrides(caught_up, "HF2801", ga = 99)), 3)
  })
})

test_that("chamber codes follow the incoming history and order is by date", {
  expanded <- transform(hf2801_raw, chamber = "House")
  early <- transform(signed, date = "2026-10-01")
  with_overrides(early, {
    h <- add_history_overrides(expanded, "HF2801", ga = 99)
    expect_equal(h$action[1], "Signed by Governor. H.J. 1197.")
    expect_equal(h$chamber[1], "House")
  })
  with_overrides(signed, {
    h <- add_history_overrides(NULL, "HF2801", ga = 99)
    expect_equal(nrow(h), 1)
  })
})
