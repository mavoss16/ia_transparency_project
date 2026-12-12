# Bill status rules (R/legislature/utils.R). These carry editorial weight:
# every status pill, funnel and outcome rate on the site comes from them.
# Histories named after a bill are trimmed from that 91st GA bill, with its
# action text verbatim; the others are minimal made-up sequences.

test_that("classify_action() sorts actions into milestones", {
  expect_equal(classify_action("Signed by Governor. S.J. 1029."), "signed")
  expect_equal(classify_action("Item vetoed, signed by Governor. H.J. 1201."), "signed")
  expect_equal(classify_action("Vetoed by Governor. H.J. 1210."), "vetoed")
  expect_equal(classify_action("Passed House, yeas 83, nays 13. H.J. 664."), "floor")
  expect_equal(classify_action("Passed Senate, yeas 46, nays 1. S.J. 723."), "floor")
  expect_equal(classify_action("Resolution adopted. H.J. 10."), "floor")
  expect_equal(classify_action("Committee report, approving bill. S.J. 384."), "committee")
  expect_equal(classify_action("Committee report, recommending amendment and passage. S.J. 307."), "committee")
  expect_equal(classify_action("Committee report approving bill, renumbered as HF 2801."), "committee")
  expect_equal(classify_action("Subcommittee recommends passage."), "subcommittee")
  expect_equal(classify_action("Subcommittee recommends amendment and passage."), "subcommittee")
  expect_equal(classify_action("Introduced, referred to Judiciary. H.J. 101."), "introduced")
  expect_equal(classify_action("Resolution filed, laid over under Rule 25. H.J. 1194."), "introduced")
  expect_true(is.na(classify_action("Immediate message. H.J. 863.")))
  expect_true(is.na(classify_action("Fiscal note.")))
  expect_true(is.na(classify_action("Reported correctly enrolled, signed by Speaker and President, and sent to Governor. H.J. 1196.")))
})

test_that("floor_chamber() names the chamber of a floor action", {
  expect_equal(floor_chamber("Passed House, yeas 58, nays 34.", "S"), "House")
  expect_equal(floor_chamber("Passed Senate, yeas 28, nays 16.", "H"), "Senate")
  expect_equal(floor_chamber("Resolution adopted.", c("S")), "Senate")
  expect_equal(floor_chamber("Resolution adopted.", "House"), "House")
  expect_true(is.na(floor_chamber("Message from Senate.", "H")))
})

test_that("parse_renumbered_target() reads committee renumberings", {
  expect_equal(parse_renumbered_target("Committee report approving bill, renumbered as HF 2801."), "HF2801")
  expect_true(is.na(parse_renumbered_target("Committee report approving bill, renumbered as .")))
  expect_true(is.na(parse_renumbered_target("Passed House, yeas 92, nays 0.")))
})

test_that("early stages come from the furthest milestone", {
  expect_equal(get_bill_status_from_history(NULL, "HF1"), "Introduced")
  expect_equal(get_bill_status_from_history(history(c("H", "Introduced, referred to Judiciary.")), "HF1"),
               "Introduced")
  expect_equal(get_bill_status_from_history(history(
    c("H", "Introduced, referred to Judiciary."),
    c("H", "Subcommittee recommends passage.")), "HF1"), "Passed subcommittee")
  expect_equal(get_bill_status_from_history(history(
    c("H", "Introduced, referred to Judiciary."),
    c("H", "Subcommittee recommends passage."),
    c("H", "Committee report, recommending passage. H.J. 885.")), "HF1"), "Passed committee")
  expect_equal(get_bill_status_from_history(history(
    c("H", "Committee report, recommending passage."),
    c("H", "Passed House, yeas 83, nays 13. H.J. 664.")), "HF1"), "Passed one chamber")
})

test_that("a bill the second chamber passed unamended passed both chambers", {
  # HF 2801 (91st): passed the House, then the Senate without amendment
  h <- history(
    c("H", "Passed House, yeas 75, nays 17. H.J. 1192."),
    c("S", "Message from House. S.J. 1044."),
    c("S", "Passed Senate, yeas 28, nays 19. S.J. 1047."),
    c("H", "Message from Senate. H.J. 1193."),
    c("H", "Reported correctly enrolled, signed by Speaker and President, and sent to Governor. H.J. 1196."))
  expect_equal(get_bill_status_from_history(h, "HF2801"), "Passed both chambers")
  # Before enrollment, too
  expect_equal(get_bill_status_from_history(h[1:4, ], "HF2801"), "Passed both chambers")
})

test_that("a refused amendment leaves the bill at Passed one chamber", {
  # HF 524 (91st): the House refused to concur in the Senate amendment
  h <- history(
    c("H", "Passed House, yeas 83, nays 13. H.J. 664."),
    c("S", "Amendment S-5013 adopted. S.J. 722."),
    c("S", "Passed Senate, yeas 46, nays 1. S.J. 723."),
    c("H", "Message from Senate. H.J. 809."),
    c("H", "Senate amendment H-8300 filed. H.J. 821."),
    c("H", "House refused to concur to Senate amendment H-8300. H.J. 850."),
    c("S", "Message from House. S.J. 763."))
  expect_equal(get_bill_status_from_history(h, "HF524"), "Passed one chamber")
  # While the amendment is pending it is not agreed either
  expect_equal(get_bill_status_from_history(h[1:5, ], "HF524"), "Passed one chamber")
})

test_that("an amendment the other chamber concurs in reaches both chambers", {
  # SF 473 (91st): the House amended it, the Senate concurred and repassed it
  h <- history(
    c("S", "Passed Senate, yeas 35, nays 14. S.J. 629."),
    c("H", "Amendment H-8353 adopted. H.J. 937."),
    c("H", "Passed House, yeas 58, nays 34. H.J. 938."),
    c("S", "Message from House, with amendment S-5200. S.J. 842."))
  expect_equal(get_bill_status_from_history(h, "SF473"), "Passed one chamber")
  h <- rbind(h, history(
    c("S", "Senate concurred with S-5200. S.J. 854."),
    c("S", "Passed Senate, yeas 28, nays 16. S.J. 854.")))
  expect_equal(get_bill_status_from_history(h, "SF473"), "Passed both chambers")
  h <- rbind(h, history(c("S", "Signed by Governor. S.J. 1029.")))
  expect_equal(get_bill_status_from_history(h, "SF473"), "Signed by Governor")
})

test_that("adopting the other chamber's amendment by number counts as agreement", {
  # HF 1003 (91st): no "concurred" line, just the amendment adopted and a repass
  h <- history(
    c("H", "Passed House, yeas 92, nays 0. H.J. 1024."),
    c("S", "Amendment S-5004 adopted. S.J. 950."),
    c("S", "Passed Senate, yeas 43, nays 0. S.J. 950."),
    c("H", "Senate amendment H-8459 filed. H.J. 1086."),
    c("H", "Amendment H-8459, yeas 57, nays 28, adopted. H.J. 1091."),
    c("H", "Passed House, yeas 85, nays 0. H.J. 1092."))
  expect_equal(get_bill_status_from_history(h, "HF1003"), "Passed both chambers")
})

test_that("chambers_agree() follows concurrences and conference committees", {
  expect_true(chambers_agree(c("Passed House, yeas 1, nays 0.", "Passed Senate, yeas 1, nays 0.")))
  expect_false(chambers_agree(c("Senate amendment H-1 filed.")))
  expect_true(chambers_agree(c("Senate amendment H-1 filed.", "House concurred in Senate amendment H-1.")))
  expect_false(chambers_agree(c("Senate amendment H-1 filed.",
                                "House concurred in Senate amendment H-1, as amended.")))
  expect_true(chambers_agree(c("Message from House, with amendment S-1.", "House receded.")))
  expect_false(chambers_agree(c("Senate refused to concur with S-1.",
                                "House conference committee appointed: A, B, C.",
                                "Conference committee report filed.")))
  expect_true(chambers_agree(c("Senate refused to concur with S-1.",
                               "Conference committee report filed.",
                               "Conference committee report adopted.")))
  expect_true(chambers_agree(c("Message from House, with amendment S-1.",
                               "Reported correctly enrolled, signed by President and Speaker, and sent to Governor.")))
})

test_that("end states: signed, item vetoed, vetoed", {
  base <- history(c("H", "Passed House, yeas 1, nays 0."), c("S", "Passed Senate, yeas 1, nays 0."))
  expect_equal(get_bill_status_from_history(rbind(base, history(c("H", "Signed by Governor. H.J. 1."))), "HF1"),
               "Signed by Governor")
  expect_equal(get_bill_status_from_history(rbind(base, history(c("H", "Item vetoed, signed by Governor. H.J. 1."))), "HF1"),
               "Signed by Governor")
  expect_equal(get_bill_status_from_history(rbind(base, history(c("H", "Vetoed by Governor. H.J. 1."))), "HF1"),
               "Vetoed")
})

test_that("resolutions end at Adopted; joint resolutions at Passed both chambers", {
  adopted_house <- history(c("H", "Resolution filed, laid over under Rule 25."), c("H", "Resolution adopted. H.J. 10."))
  expect_equal(get_bill_status_from_history(adopted_house, "HR1"), "Adopted")
  # A concurrent resolution needs both chambers
  expect_equal(get_bill_status_from_history(adopted_house, "HCR1"), "Passed one chamber")
  expect_equal(get_bill_status_from_history(rbind(adopted_house, history(c("S", "Resolution adopted. S.J. 20."))), "HCR1"),
               "Adopted")
  sjr <- history(
    c("S", "Passed Senate, yeas 32, nays 15. S.J. 798."),
    c("H", "Passed House, yeas 57, nays 21. H.J. 1151."),
    c("S", "Message from House. S.J. 1015."),
    c("S", "Sent to Secretary of State. S.J. 1028."))
  expect_equal(get_bill_status_from_history(sjr, "SJR11"), "Passed both chambers")
})

test_that("every status the rules return is on the status scale", {
  returned <- c("Introduced", "Passed subcommittee", "Passed committee", "Passed one chamber",
                "Passed both chambers", "Vetoed", "Signed by Governor", "Adopted")
  expect_setequal(returned, names(STATUS_LEVELS))
  expect_true(STATUS_LEVELS[["Passed both chambers"]] > STATUS_LEVELS[["Passed one chamber"]])
  expect_true(STATUS_LEVELS[["Signed by Governor"]] > STATUS_LEVELS[["Vetoed"]])
})

test_that("status_track() gives each bill type its stepper steps", {
  expect_equal(status_track("HR5"), c("Introduced", "Passed subcommittee", "Passed committee", "Adopted"))
  expect_equal(status_track("SCR3"), c("Introduced", "Passed subcommittee", "Passed committee",
                                       "Passed one chamber", "Adopted"))
  expect_equal(tail(status_track("HJR2"), 1), "Passed both chambers")
  expect_equal(tail(status_track("HF1"), 1), "Signed by Governor")
  expect_equal(tail(status_track("HF1", "Vetoed"), 1), "Vetoed")
  # Every step is a status on the scale
  for (b in c("HF1", "SF1", "HR1", "HCR1", "HJR1")) expect_true(all(status_track(b) %in% names(STATUS_LEVELS)))
})
