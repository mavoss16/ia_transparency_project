# Deploying the site from a `gh-pages` branch

A plan doc, updated in place. **Switched 2026-12-13**: Pages serves `gh-pages` `/`,
and the first hand-run Daily Update (run 49133904044) published to it. Decided 2026-12-13 (ROADMAP **Decide**, recommended
in the 2026-11-14 review): the rendered site moves off `main` to an orphan
`gh-pages` branch that holds **one commit**, replaced on every publish. Main keeps
code, data and `render_manifest.csv`.

## Why

- `main`'s `.git` was 1.1 GB on 2026-12-13 and grew every night: even runs that
  render no pages committed ~15 files of timestamps and widget IDs.
- The 92nd GA switch renders several hundred pages, and the forced bill
  re-renders (ROADMAP) rewrite ~4,200 more. None of it needs history.
- Campaign finance pages wouldn't fit in a committed `docs/`.

Why not `actions/deploy-pages` (artifact deploy): incremental rendering needs the
previous output on disk, so every run would need the last site anyway. A branch
gives that for free (shallow checkout) and keeps the legacy Pages build, so the
switch changes as little as possible.

## How it works

- Each rendering workflow (daily, render backlog, lobbying) checks `gh-pages` out
  into `docs/` (`actions/checkout`, `ref: gh-pages`, `path: docs`, depth 1),
  renders into it as before, then runs `.github/actions/publish-site/`.
- `publish.sh` stages everything in `docs/`, amends the branch's single commit,
  and force-pushes **leased on the commit it started from**: if anyone published
  in the meantime the push fails instead of overwriting. It refuses when `docs/`
  isn't on `gh-pages` or when `CNAME` is missing.
- The workflow then commits data and the manifest to main, but **restores
  `render_manifest.csv` if publishing failed**: the manifest must list only pages
  that are live, or they'd never re-render.
- The daily run's validation gate is now its own step; when it fails, nothing is
  published or committed (as before).
- `docs/` is in `.gitignore` on main. Main's existing history still holds the old
  HTML; shrinking `.git` means rewriting history (see "Later").

## Working locally

`docs/` is a git worktree of `gh-pages`, so local renders build on the live site
and can be published. One-time setup (from the repo root, after the switch):

```powershell
git fetch origin gh-pages
Remove-Item -Recurse -Force docs
git worktree add docs gh-pages
```

Before rendering, bring it up to date. CI replaces the commit every run, so
reset rather than pull:

```powershell
git -C docs fetch origin gh-pages
git -C docs reset --hard origin/gh-pages
```

To publish a local render (e.g. `about.qmd`, or `patch_rendered_pages()`), check
that no pipeline workflow is running, then:

```powershell
bash .github/actions/publish-site/publish.sh "Re-render about page"
```

and commit `render_manifest.csv` to main if it changed.

## Switch steps (done 2026-12-13)

- [x] No pipeline workflow running or queued.
- [x] Seed `gh-pages` from main's current `docs/` as one root commit:
      `git push origin $(git commit-tree HEAD:docs -m "Site as of <sha>"):refs/heads/gh-pages`
      (no checkout needed; reuses the exact blobs).
- [x] Point Pages at `gh-pages` `/` (Settings → Pages, or
      `gh api -X PUT repos/{owner}/{repo}/pages -f "source[branch]=gh-pages" -f "source[path]=/"`).
      Check the build finishes and the custom domain and HTTPS still hold.
      Changing the source didn't start a build; `gh api -X POST repos/{owner}/{repo}/pages/builds` did.
- [x] Push main: workflows, publish action, `.gitignore`, and `git rm -r --cached docs`.
- [x] Convert the local `docs/` to a worktree (above).
- [x] Run **Daily Update** by hand; check it publishes to `gh-pages` (one commit)
      and commits only data and the manifest to main. It published 11 files and
      Pages deployed the new commit.

## Later

- Rewrite main's history to drop `docs/` (`git filter-repo --path docs
  --invert-paths`) to actually shrink `.git`. Force-pushes main and invalidates
  every clone and open branch; needs its own decision.
- Consider `.nojekyll` on `gh-pages`: the legacy build runs Jekyll over ~10,000
  files, and one Pages deploy has timed out. Left out of the switch to change
  one thing at a time.
