# R/legislature/ui_helpers.R
# Legislature-specific UI helpers: components that carry bill / vote /
# legislator vocabulary, or map legislature values onto shared components.
#
# The domain-neutral components (ui_pill, ui_stat_card, ui_stat_grid,
# ui_bar_list, ui_stepper, ui_share_bar, gt_theme_ia) live in R/ui_helpers.R
# and are sourced below, so templates need only source this file to get both.
#
# Usage: source(here::here("R/legislature/ui_helpers.R"))
# Requires: htmltools, dplyr, stringr, scales, reactable (all already in renv)

source(here::here("R/ui_helpers.R"))

library(htmltools)
library(stringr)

# ------------------------------------------------------------------
# Title cleanup
# ------------------------------------------------------------------

#' Strip LegiScan boilerplate from a bill title.
#' "A bill for an act relating to X, and including effective date
#'  provisions. (Formerly HSB 1; See HF 2.) Effective date: 07/01/2026."
#'  -> title "X", formerly "HSB 1", effective "July 1, 2026"
#'
#' The tail notes are the Legislature's: "(Formerly …)" names earlier
#' numbers, "(See …)" points to a renumbered successor (the bill page's
#' related legislation shows it), and "Effective date:" / "Applicability
#' date:" (either capitalization) list dates, "Enactment" or "Conditional".
#' Body text like "including effective date provisions" has no colon and
#' is left alone, apart from the boilerplate removed below.
#' @return list(title, formerly, effective, meta); formerly and effective
#'   are NA when absent; meta joins them with " · "
clean_bill_title <- function(title) {
  notes <- str_extract_all(title, "\\((Formerly|See)\\b[^)]*\\)\\.?")[[1]]
  formerly <- str_match(notes, "Formerly ([^;)]+)")[, 2]
  formerly <- formerly[!is.na(formerly)]
  formerly <- if (length(formerly)) str_remove(str_squish(formerly[1]), "\\.$") else NA_character_

  eff <- str_match(title, "(?i)\\beffective date:\\s*([^.]*?)\\.(\\s|$)")[, 2]
  effective <- if (is.na(eff)) NA_character_ else format_title_dates(eff)

  main <- title |>
    str_remove_all("\\((Formerly|See)\\b[^)]*\\)\\.?") |>
    str_remove_all("(?i)\\b(effective|applicability) date:\\s*[^.]*?\\.(?=\\s|$)") |>
    str_remove("^A (bill for an act|joint resolution|resolution|concurrent resolution)\\s*(relating to\\s*)?") |>
    str_remove(",?\\s*and including effective date( and applicability)? provisions") |>
    str_remove(",?\\s*and making penalties applicable") |>
    str_remove(",?\\s*and providing penalties") |>
    str_squish() |>
    str_remove("[.,]$")

  # Sentence-case the first letter
  substr(main, 1, 1) <- toupper(substr(main, 1, 1))

  meta <- c(if (!is.na(formerly)) paste("Formerly", formerly),
            if (!is.na(effective)) paste("Effective", effective))
  list(title = main, formerly = formerly, effective = effective,
       meta = paste(meta, collapse = " \u00b7 "))
}

#' "07/01/2026, Enactment, Conditional" -> "July 1, 2026; on enactment;
#' conditional", first letter capitalized. Dates read as on the rest of the
#' site; anything else is kept, lowercased.
format_title_dates <- function(x) {
  parts <- str_squish(str_split(x, ",")[[1]])
  parts <- parts[parts != ""]
  out <- vapply(parts, function(p) {
    d <- suppressWarnings(as.Date(p, format = "%m/%d/%Y"))
    if (!is.na(d) && str_detect(p, "^\\d{1,2}/\\d{1,2}/\\d{4}$")) str_squish(format(d, "%B %e, %Y"))
    else if (tolower(p) == "enactment") "on enactment"
    else tolower(p)
  }, character(1), USE.NAMES = FALSE)
  out <- paste(out, collapse = "; ")
  paste0(toupper(substr(out, 1, 1)), substr(out, 2, nchar(out)))
}

# ------------------------------------------------------------------
# Domain pills (wrap the shared ui_pill)
# ------------------------------------------------------------------

#' Map a bill status string to a pill. Adopted resolutions share the signed
#' style: both are finished, not in progress.
status_pill <- function(status) {
  type <- dplyr::case_when(
    str_detect(status, regex("signed|^adopted",  ignore_case = TRUE)) ~ "signed",
    str_detect(status, regex("vetoed",  ignore_case = TRUE)) ~ "vetoed",
    str_detect(status, regex("passed",  ignore_case = TRUE)) ~ "progress",
    TRUE ~ "neutral"
  )
  ui_pill(status, type)
}

#' status_pill() as a reactable cell renderer, for tables too long to carry
#' one tag per row. Keep the two in step.
status_pill_js <- reactable::JS(
  "function(cell) {
     const s = cell.value || '';
     const type = /signed|^adopted/i.test(s) ? 'signed' : /vetoed/i.test(s) ? 'vetoed' :
                  /passed/i.test(s) ? 'progress' : 'neutral';
     return '<span class=\"ia-pill ia-pill-' + type + '\">' + s + '</span>';
   }"
)

#' Lobbying position pill (For / Against / Undecided / Withdrawn). Outlined,
#' so a position never reads as a bill status.
position_pill <- function(position) {
  ui_pill(position, paste0("pos-", str_to_lower(position)))
}

#' position_pill() as a reactable cell renderer. Keep the two in step.
position_pill_js <- reactable::JS(
  "function(cell) {
     const s = cell.value || '';
     return '<span class=\"ia-pill ia-pill-pos-' + s.toLowerCase() + '\">' + s + '</span>';
   }"
)

#' Vote pill (Yea / Nay / Absent / NV)
vote_pill <- function(vote) {
  type <- dplyr::case_when(
    str_detect(vote, regex("^yea",    ignore_case = TRUE)) ~ "yea",
    str_detect(vote, regex("^nay",    ignore_case = TRUE)) ~ "nay",
    str_detect(vote, regex("absent|nv", ignore_case = TRUE)) ~ "absent",
    TRUE ~ "neutral"
  )
  ui_pill(vote, type)
}

#' What happened in a period ("Passed House", ...), for the weekly summary.
#'
#' Events are not statuses, so they never look like status pills: an outlined
#' chip for the furthest event, then a count of the earlier ones. Filled pills
#' are kept for where a bill stands now.
#'
#' labels: milestone labels, furthest first (period_group_rows()); empty for
#'   groups with only procedural actions.
event_chips <- function(labels) {
  if (length(labels) == 0) return(span(class = "ia-event ia-event-quiet", "Other activity"))
  n_earlier <- length(labels) - 1
  span(class = "ia-events",
    span(class = "ia-event", labels[1]),
    if (n_earlier > 0)
      span(class = "ia-event-more",
           sprintf("+ %d earlier step%s", n_earlier, if (n_earlier == 1) "" else "s"))
  )
}

# ------------------------------------------------------------------
# Weekly activity table (reactable, one row per bill group)
# ------------------------------------------------------------------

#' rows: output of period_group_rows() (R/legislature/06_weekly_activity.R).
#' bill_prefix: relative path from the page to the legislation directory.
#' period_label: column header for what happened ("This week" / "This day").
#'
#' The data columns are plain text, so the search box matches bill numbers
#' and titles; cells render links, event chips and status pills from them. Each row expands to
#' the period's actions for every group member, milestones in full ink and
#' procedural actions muted.
activity_table <- function(rows, bill_prefix = bill_dir_href(up = 1),
                           period_label = "This week", page_size = 25) {
  events_html <- \(labels) as.character(event_chips(labels))

  df <- tibble::tibble(
    bills  = vapply(rows$bills, \(b) paste(str_replace(b, "^([A-Z]+)(\\d+)$", "\\1 \\2"), collapse = ", "), character(1)),
    title  = vapply(rows$title, \(t) if (is.na(t)) "" else clean_bill_title(t)$title, character(1)),
    period = vapply(rows$milestones, \(m) if (length(m)) paste(m, collapse = "; ") else "Other activity", character(1)),
    status = rows$group_status,
    rank   = rows$rank
  )

  bills_cell <- function(value, index) {
    paste(vapply(rows$bills[[index]], \(b) as.character(format_bill_link(b, bill_prefix)), character(1)),
          collapse = "<span class=\"ia-act-sep\"> · </span>")
  }

  details <- function(index) {
    acts <- rows$actions[[index]]
    multi_bill <- length(unique(acts$bill)) > 1
    items <- lapply(seq_len(nrow(acts)), function(i) {
      div(class = paste("ia-act-row", if (!acts$counted[i]) "ia-act-procedural"),
        span(class = "ia-act-date", str_squish(format(acts$date[i], "%b %e"))),
        if (multi_bill) span(class = "ia-act-bill", str_replace(acts$bill[i], "^([A-Z]+)(\\d+)$", "\\1 \\2")),
        span(class = "ia-act-chamber", acts$chamber[i]),
        span(class = "ia-act-text", acts$action[i])
      )
    })
    # Real <a> tags, not HTML() strings: reactable serializes details to
    # React elements, where an HTML() string is rendered as escaped text
    member_bills <- rows$bills[[index]]
    links <- lapply(seq_along(member_bills), \(i) tagList(
      if (i > 1) " · ",
      a(href = paste0(bill_prefix, member_bills[i], ".html"),
        str_replace(member_bills[i], "^([A-Z]+)(\\d+)$", "\\1 \\2"))
    ))
    div(class = "ia-act-details",
      div(class = "ia-act-list", items),
      div(class = "ia-act-footer", "Full history: ", links)
    )
  }

  # On phones the period and status columns are hidden (custom.scss), and the
  # period's events move under the title instead
  title_cell <- function(value, index) {
    tagList(
      div(class = "ia-clamp-3", value),
      div(class = "ia-mobile-pills", event_chips(rows$milestones[[index]]))
    )
  }

  reactable::reactable(
    df,
    columns = list(
      bills  = reactable::colDef(name = "Bills", cell = bills_cell, html = TRUE, minWidth = 80, maxWidth = 170),
      title  = reactable::colDef(name = "Title", minWidth = 180, cell = title_cell),
      period = reactable::colDef(name = period_label, minWidth = 150,
                                 cell = \(value, index) events_html(rows$milestones[[index]]), html = TRUE,
                                 class = "ia-col-period", headerClass = "ia-col-period"),
      status = reactable::colDef(name = "Status now", minWidth = 140,
                                 cell = \(value) as.character(status_pill(value)), html = TRUE,
                                 class = "ia-col-status", headerClass = "ia-col-status"),
      rank   = reactable::colDef(show = FALSE)
    ),
    details = details,
    defaultSorted = list(rank = "desc"),
    searchable = TRUE,
    defaultPageSize = page_size,
    highlight = TRUE,
    language = reactable::reactableLang(searchPlaceholder = "Search bills or titles")
  )
}

# ------------------------------------------------------------------
# Paired bars: individual bill vs bill group
# ------------------------------------------------------------------

#' Stays domain-specific: the legend labels name bills.
#' df needs columns: label, ind, grp.
ui_paired_bars <- function(df) {
  max_n <- max(c(df$ind, df$grp))
  rows <- lapply(seq_len(nrow(df)), function(i) {
    w_ind <- sprintf("%.1f%%", 100 * df$ind[i] / max_n)
    w_grp <- sprintf("%.1f%%", 100 * df$grp[i] / max_n)
    div(class = "ia-bar-row",
      div(class = "ia-bar-label", df$label[i]),
      div(class = "ia-bar-pair",
        div(class = "ia-bar-inline",
          div(class = "ia-bar-track", div(class = "ia-bar-fill", style = paste0("width:", w_ind, "; background:#55524a"))),
          span(class = "ia-bar-count", format(df$ind[i], big.mark = ","))
        ),
        div(class = "ia-bar-inline",
          div(class = "ia-bar-track", div(class = "ia-bar-fill ia-bar-fill-light", style = paste0("width:", w_grp))),
          span(class = "ia-bar-count-soft", format(df$grp[i], big.mark = ","))
        )
      ),
      div()  # third grid column unused here
    )
  })
  tagList(
    div(class = "ia-legend", style = "margin-bottom: 0.8rem",
      span(span(class = "ia-legend-swatch", style = "background:#55524a"), "Individual bill"),
      span(span(class = "ia-legend-swatch", style = "background:#c5c1b4"), "Bill group")
    ),
    div(class = "ia-bar-list", rows)
  )
}

# ------------------------------------------------------------------
# Profile header (legislator detail pages)
# ------------------------------------------------------------------

#' tenure: optional line under the meta line ("First elected to the Iowa House
#'   in 2018 · re-elected 2020, 2022 and 2024"), from tenure_text()
ui_profile_header <- function(name, party, role_label, district, notice = NULL, links = NULL,
                              tenure = NULL) {
  party_class <- if (party == "D") "ia-profile-header party-d" else "ia-profile-header"
  party_label <- if (party == "D") "DEMOCRAT" else "REPUBLICAN"
  div(class = party_class,
    div(class = "ia-profile-name-row",
      h1(name),
      ui_pill(party_label, tolower(party))
    ),
    div(class = "ia-profile-meta", paste0(role_label, " · District ", district, " · Iowa")),
    if (!is.null(tenure)) div(class = "ia-profile-tenure", tenure),
    if (!is.null(notice)) div(class = "ia-notice", HTML(notice)),
    if (!is.null(links)) div(style = "margin-top:0.9rem", links)
  )
}

# ------------------------------------------------------------------
# Legislator table (reactable, replaces the static gt version)
# ------------------------------------------------------------------

#' df must have: name_link (HTML), party, district, bills_sponsored,
#' sole_sponsored, votes_cast, with_party_pct, participation_rate (0-1).
#' Optional: is_former (logical) renders a gray "FORMER" chip after the name.
legislator_table <- function(df) {
  pct_bar <- function(value) {
    if (is.na(value)) {
      return(htmltools::div(class = "ia-cellbar-num", style = "color:#8a877e", "—"))
    }
    low <- value < 0.6
    htmltools::div(class = "ia-cellbar",
      htmltools::div(class = "ia-cellbar-track",
        htmltools::div(class = paste("ia-cellbar-fill", if (low) "low"),
                       style = sprintf("width:%.1f%%", 100 * value))),
      htmltools::div(class = "ia-cellbar-num",
                     style = if (low) "color:#7d5c17" else NULL,
                     sprintf("%.1f%%", 100 * value))
    )
  }
  name_cell <- function(value, index) {
    dot <- if (df$party[index] == "R") "ia-dot ia-dot-r" else "ia-dot ia-dot-d"
    chip <- if (!is.null(df$is_former) && isTRUE(df$is_former[index]))
      "<span class=\"ia-chip-former\">FORMER</span>" else ""
    # Return a single raw-HTML string (colDef html = TRUE); a tagList wrapping
    # HTML() gets escaped by reactable, so build the markup directly.
    paste0("<span class=\"", dot, "\"></span>", value, chip)
  }

  reactable::reactable(
    df |> dplyr::select(-party, -dplyr::any_of("is_former")),
    columns = list(
      name_link = reactable::colDef(name = "Name", cell = name_cell, html = TRUE, minWidth = 170),
      district = reactable::colDef(name = "District", width = 90),
      bills_sponsored = reactable::colDef(name = "Sponsored", width = 100, align = "right"),
      sole_sponsored = reactable::colDef(name = "Sole", width = 70, align = "right"),
      votes_cast = reactable::colDef(name = "Votes cast", width = 90, align = "right"),
      with_party_pct = reactable::colDef(name = "Party Alignment", cell = pct_bar, minWidth = 140),
      participation_rate = reactable::colDef(name = "Participation", cell = pct_bar, minWidth = 140)
    ),
    defaultSorted = "district",
    searchable = TRUE,
    defaultPageSize = 25,
    highlight = TRUE
  )
}

# ------------------------------------------------------------------
# Session switcher for section index pages
# ------------------------------------------------------------------

#' One line listing every session a section index exists for, newest first,
#' with the one on screen marked and the others linked. NULL while the
#' section has a single session, so nothing shows until there's a choice.
#' Links are relative to the section directory (session_index_href()), so it
#' works on both index.html and ga91.html.
#' @param section "legislation", "legislators" or "lobbying" (section_gas())
#' @param ga The session the page shows
session_nav <- function(section, ga) {
  gas <- rev(section_gas(section))
  if (length(gas) < 2) return(invisible(NULL))  # invisible: knitr would print "NULL"

  items <- lapply(gas, function(g) {
    label <- paste0(ga_ordinal(g), " · ", ga_years(g), if (g == CURRENT_GA) " (current)")
    if (g == ga) tags$strong(`aria-current` = "page", label)
    else tags$a(href = session_index_href(g), label)
  })
  sep <- span(class = "ia-session-sep", `aria-hidden` = "true", HTML(" &middot; "))
  joined <- lapply(seq_along(items), \(i) tagList(if (i > 1) sep, items[[i]]))

  tags$nav(class = "ia-session-nav", `aria-label` = "General Assembly",
    span(class = "ia-session-nav-label", "General Assembly: "),
    joined
  )
}
