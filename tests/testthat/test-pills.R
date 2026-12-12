# The R pill helpers and their reactable JS renderers (R/legislature/ui_helpers.R)
# must give the same class for the same value, or a status looks different in
# the legislation index than on a bill page. The JS can't run here, so these
# tests read its conditions out of the source and apply them in R; JS and R
# regexes agree on the simple patterns used.

pill_class <- function(tag) sub("^ia-pill ", "", tag$attribs$class)

# The ordered `/pattern/i.test(s) ? 'type'` conditions in a JS renderer, and
# its fallback type.
js_conditions <- function(js) {
  src <- as.character(js)
  m <- regmatches(src, gregexpr("/([^/]+)/i\\.test\\(s\\)\\s*\\?\\s*'([a-z-]+)'", src))[[1]]
  list(
    patterns = sub("^/([^/]+)/.*$", "\\1", m),
    types    = sub("^.*'([a-z-]+)'$", "\\1", m),
    fallback = sub("^.*:\\s*'([a-z-]+)';.*$", "\\1", gsub("\\s+", " ", src))
  )
}

js_type <- function(conds, value) {
  for (i in seq_along(conds$patterns)) {
    if (grepl(conds$patterns[i], value, ignore.case = TRUE, perl = TRUE)) return(conds$types[i])
  }
  conds$fallback
}

test_that("status_pill_js classes every status as status_pill does", {
  conds <- js_conditions(status_pill_js)
  expect_gt(length(conds$patterns), 0)
  for (s in names(STATUS_LEVELS)) {
    expect_equal(paste0("ia-pill-", js_type(conds, s)), pill_class(status_pill(s)), label = s)
  }
})

test_that("status pills: finished, vetoed and in-progress states look different", {
  expect_equal(pill_class(status_pill("Signed by Governor")), "ia-pill-signed")
  expect_equal(pill_class(status_pill("Adopted")), "ia-pill-signed")
  expect_equal(pill_class(status_pill("Vetoed")), "ia-pill-vetoed")
  expect_equal(pill_class(status_pill("Passed one chamber")), "ia-pill-progress")
  expect_equal(pill_class(status_pill("Introduced")), "ia-pill-neutral")
})

test_that("position_pill_js classes every position as position_pill does", {
  src <- as.character(position_pill_js)
  expect_match(src, "ia-pill-pos-' + s.toLowerCase()", fixed = TRUE)
  for (p in c("For", "Against", "Undecided", "Withdrawn")) {
    expect_equal(pill_class(position_pill(p)), paste0("ia-pill-pos-", tolower(p)), label = p)
  }
})
