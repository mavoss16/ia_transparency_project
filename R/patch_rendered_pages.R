# patch_rendered_pages.R
#
# Brings already-rendered pages in docs/ up to date with site-wide changes to
# site/_quarto.yml, without re-rendering them. Every page carries its own copy
# of the navbar and <head>, so a navbar or header change otherwise reaches a
# page only when it next re-renders (~9 h for all bills), and frozen sessions
# never re-render. New renders get the same markup from _quarto.yml itself, so
# each patch is written to match Quarto's output exactly and is idempotent.
#
# Usage:
#   source("R/patch_rendered_pages.R")
#   patch_rendered_pages()        # all patches; then publish docs/ (see
#                                 # .github/actions/publish-site/publish.sh)

library(here)
source(here("R/legislature/session.R"))  # ga_label(), ga_years(), ga_slug()
library(purrr)
library(readr)
library(stringr)

# The analytics snippet, shared with _quarto.yml (include-in-header). Absent
# until analytics is set up; patch_analytics() then does nothing.
ANALYTICS_INCLUDE <- here("site", "_analytics.html")

rendered_pages <- function(docs_dir = here("docs")) {
  list.files(docs_dir, pattern = "\\.html$", recursive = TRUE, full.names = TRUE) |>
    discard(\(p) str_detect(p, "/site_libs/"))
}

#' Add the right-hand "About" navbar item to a page's HTML.
#'
#' Matches the end of the left navbar list (its last item is Lobbying) and
#' reuses that link's relative prefix, so the About link resolves from any
#' depth. Pages that already have it, or have no navbar, come back unchanged.
add_about_link <- function(html) {
  if (str_detect(html, fixed('<span class="menu-text">About</span>'))) return(html)
  pattern <- regex(paste0(
    '(href="((?:\\.\\.?/)*)lobbying/index\\.html"[^>]*>\\s*\\r?\\n',
    '<span class="menu-text">Lobbying</span></a>\\r?\\n  </li>  \\r?\\n</ul>)(\\r?\\n)'
  ))
  m <- str_match(html, pattern)
  if (is.na(m[1, 1])) return(html)
  prefix <- if (nzchar(m[1, 3])) m[1, 3] else "./"
  nl <- m[1, 4]
  about <- paste0(
    '            <ul class="navbar-nav navbar-nav-scroll ms-auto">', nl,
    '  <li class="nav-item">', nl,
    '    <a class="nav-link" href="', prefix, 'about.html"> ', nl,
    '<span class="menu-text">About</span></a>', nl,
    '  </li>  ', nl,
    '</ul>', nl
  )
  str_replace(html, pattern, paste0("\\1\\3", about))
}

#' Insert the analytics snippet before </head>, once.
add_analytics <- function(html, snippet) {
  if (str_detect(html, fixed("cloudflareinsights.com"))) return(html)
  str_replace(html, fixed("</head>"), paste0(snippet, "\n</head>"))
}

#' Name the session on a bill or committee page rendered before 2026-12-12,
#' as the templates now do: in the <title>, in a bill's breadcrumb (linking
#' its own session's Legislation index) and first in a committee's meta row.
#' Bill numbers and committee names repeat across sessions, and frozen pages
#' never re-render.
#' @param html The page
#' @param ga Its General Assembly (from the ga{N}/ folder)
add_session_label <- function(html, ga) {
  label <- ga_label(ga)
  if (!str_detect(html, fixed(paste0(" · ", label, " – ")))) {
    html <- str_replace(html, "<title>([^<]*?) – Iowa Transparency Project</title>",
                        paste0("<title>\\1 · ", label, " – Iowa Transparency Project</title>"))
  }
  crumb <- '<p><a href="../index.html">Legislation</a> / '
  if (str_detect(html, paste0(str_replace_all(crumb, "([.()])", "\\\\\\1"), "[A-Z]"))) {
    html <- str_replace(html, fixed(crumb),
                        paste0(crumb, '<a href="../', ga_slug(ga), '.html">', label, "</a> / "))
  }
  session_item <- paste0("<span>", label, " (", ga_years(ga), ")</span>")
  if (str_detect(html, '<span class="ia-bill-eyebrow">[A-Z]+ COMMITTEE</span>') &&
      !str_detect(html, fixed(session_item))) {
    html <- str_replace(html, '(<div class="ia-bill-meta">)(\\r?\\n)', paste0("\\1\\2", session_item, "\\2"))
  }
  html
}

#' Remove the "NULL" printed under an archived legislator page's district map.
#'
#' _legislator_summary.qmd printed `district_extra`, which archive pages set
#' to NULL, until 2026-12-12; a fresh render has no cell there at all.
remove_null_output <- function(html) {
  str_remove(html, regex(paste0(
    '<div class="cell">\\r?\\n<div class="cell-output cell-output-stdout">\\r?\\n',
    '<pre><code>NULL</code></pre>\\r?\\n</div>\\r?\\n</div>\\r?\\n'
  )))
}

patch_pages <- function(paths, patch) {
  changed <- 0L
  for (p in paths) {
    html <- read_file(p)
    new <- patch(html)
    if (!identical(new, html)) {
      write_file(new, p)
      changed <- changed + 1L
    }
  }
  changed
}

patch_about_link <- function(paths = rendered_pages()) {
  n <- patch_pages(paths, add_about_link)
  message("About link added to ", n, " of ", length(paths), " pages")
  invisible(n)
}

patch_analytics <- function(paths = rendered_pages(), include = ANALYTICS_INCLUDE) {
  if (!file.exists(include)) {
    message("No ", include, "; analytics not patched")
    return(invisible(0L))
  }
  snippet <- str_trim(read_file(include))
  n <- patch_pages(paths, \(html) add_analytics(html, snippet))
  message("Analytics added to ", n, " of ", length(paths), " pages")
  invisible(n)
}

patch_session_labels <- function(paths = rendered_pages()) {
  session_pages <- str_subset(paths, "/(legislation|committees)/ga\\d+/[^/]+\\.html$")
  gas <- as.integer(str_match(session_pages, "/ga(\\d+)/")[, 2])
  n <- sum(map2_int(split(session_pages, gas), as.integer(names(split(session_pages, gas))),
                    \(p, g) patch_pages(p, \(html) add_session_label(html, g))))
  message("Session named on ", n, " of ", length(session_pages), " bill and committee pages")
  invisible(n)
}

patch_null_output <- function(paths = rendered_pages()) {
  archive_pages <- str_subset(paths, "/legislators/ga\\d+/[^/]+\\.html$")
  n <- patch_pages(archive_pages, remove_null_output)
  message("Stray NULL removed from ", n, " of ", length(archive_pages), " archived legislator pages")
  invisible(n)
}

patch_rendered_pages <- function(docs_dir = here("docs")) {
  paths <- rendered_pages(docs_dir)
  patch_about_link(paths)
  patch_analytics(paths)
  patch_session_labels(paths)
  patch_null_output(paths)
  # The session labels change page titles: rebuild search.json and the
  # sitemap with finish_site_output() (R/site_index.R) afterwards.
  invisible(NULL)
}
