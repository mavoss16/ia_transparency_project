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
#   patch_rendered_pages()        # all patches; then commit docs/

library(here)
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

patch_rendered_pages <- function(docs_dir = here("docs")) {
  paths <- rendered_pages(docs_dir)
  patch_about_link(paths)
  patch_analytics(paths)
  # Patching doesn't change any page's text, so search.json needs no rebuild.
  invisible(NULL)
}
