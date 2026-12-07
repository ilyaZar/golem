---
title: "golem: autoreload and background apps"
subtitle: "Problem surface, prior work, and a proposed architecture"
date: 2026-12-07
---

# Scope and sources

This report covers two long-standing golem wishes that turn out to be one
problem:

- **autoreload**: run an app locally, edit code, and see the change in the
  running app without restarting it by hand
- **background apps**: run the app outside the console so the R session stays
  free, and so several apps (or an agent) can be managed from one place

Sources: the golem issues and PRs below (read in full with `gh`), the
`{shiny}` NEWS and source of the locally installed shiny 1.15.0, the
draft branch `origin/feat-autoreload` (commit `e54d8472`), and a web review of
Positron and the Shiny VS Code extension. Claims not verified locally are
marked *(unverified)*.

Status codes used in the tables: **fits** = still the right idea today,
**partial** = idea valid but the mechanics are outdated or incomplete,
**obsolete** = solved upstream or superseded.

# Part 1: Issues and PRs

## Timeline at a glance

| Item             | Opened  | State           | Topic                                  |
| ---------------- | ------- | --------------- | -------------------------------------- |
| #163             | 2019-09 | closed 2020-09  | `run_dev()` as function; new R session |
| #263             | 2019-11 | **open** (bug)  | `shiny.autoreload` does not work       |
| #627             | 2021-03 | closed (dup)    | reload app on minor changes            |
| PR #714          | 2021-07 | closed unmerged | restart-on-change autoreload           |
| #896 / disc #897 | 2022-08 | closed          | best practice without autoreload       |
| #1145            | 2024-06 | **open**        | run the app as a background job        |
| #1185            | 2025-01 | **open**        | golem development in Positron          |
| #1193            | 2025-04 | closed          | open `run_dev()` in the browser        |

## #163: Refactor the run_dev script (2019-09, closed 2020-09)

**Problem.** Colin Fay proposed two things: turn `dev/run_dev.R` into a
function, and allow the app to run in a new R session.

**Solutions discussed.**

- `processx::process$new("R", c("-e", "...;pkgload::load_all();run_app()"))`
  with a fixed port and `browseURL()`. Downside noted at the time: no live
  logs from the app.
- `rstudioapi::terminalExecute()` (suggested by @Cervangirard), wrapped in an
  R6 `GolemLaunch` class with `stop()`, `get_buffer()`, `is_running()`.
  RStudio-only.
- Users asked for `options(shiny.autoreload = TRUE)` in `run_dev()`; Colin
  split that out into #263.

**Outcome.** `golem::run_dev()` became a function. The new-session part was
never built.

## #263: shiny.autoreload in {golem} (2019-11, open, label `bug`)

The canonical issue: 34 comments over four years.

**Problem.** `options(shiny.autoreload = TRUE)` has no effect on golem apps.

**Root cause** (Colin Fay, 2019-11-01, via `trace()`): shiny starts its file
monitor (`initAutoReloadMonitor()`) only when `runApp()` receives a
*directory*. golem's `run_app()` returns a `shinyApp` object, so the monitor
never starts. Shiny still tracks this as rstudio/shiny#3964 (open since
2024-01).

**Second root cause** (@mik3y64, 2019-11): even when the monitor runs, shiny
only re-sourced `app.R`/`ui.R`/`server.R`; edits to modules and other support
files refreshed the browser but showed old code (rstudio/shiny#2711, closed
2025-04 by shiny 1.11.0).

**Solutions discussed.**

| Approach                      | Who, when          | Kind              |
| ----------------------------- | ------------------ | ----------------- |
| `entr` shell watcher          | julianstanley 2020 | restart           |
| timed JS page reload          | gueyenono 2020     | blind reload      |
| reload script + `{shrtcts}`   | gorgitko 2020      | manual restart    |
| root `app.R` + dir `runApp()` | Colin Fay 2021-02  | shiny native      |
| "do it in `run_dev()`"        | Colin Fay 2021-04  | maintainer stance |
| processx + mtime hash         | Colin Fay 2021-07  | restart           |
| `autorelaod` branch (PR #714) | Cervangirard 2021  | restart           |
| `autoreload.fix` package      | vreederene-90 2022 | refresh shortcut  |
| patch `cachedFuncWithFile`    | toscm 2022         | patch shiny       |
| `watchr` package              | tomjemmett 2023    | callr restart     |

- `entr`: a bash loop watches `R/` and kills and reruns `run_dev.R`.
- JS reload: `setTimeout(location.reload)` in an app JS file.
- `{shrtcts}`: a keyboard shortcut kills the app via a pid file and restarts
  it in an RStudio terminal.
- root `app.R`: create it with `add_rstudioconnect_file()`, then
  `options(shiny.autoreload = TRUE); shiny::runApp(here::here())` so shiny's
  monitor starts.
- Colin's prototype: `processx` runs `Rscript -e golem::run_dev()`; a `later`
  loop hashes the mtimes of `R/` and `inst/` and restarts on change; logs to a
  file or the parent console.
- `cachedFuncWithFile` patch: re-source the app on any support-file change,
  the same as what shiny 1.11.0 later shipped.
- `watchr`: runs `golem::run_dev()` in a `callr` background task and restarts
  it when `R/`, `golem-config.yml` or `DESCRIPTION` change; no browser
  reconnect.

Reported problems with the workarounds: the root-`app.R` route refreshed the
page but did not show UI changes (shiny#2711); the branch build opened a new
browser tab on every reload and ignored the RStudio viewer (gacolitti,
2022-04).

## #627: Reload app on minor changes (2021-03, closed as duplicate)

User wanted browser refresh to pick up module and CSS edits. The #263
workaround refreshed the page without showing changes (shiny#2711). Closed as
a duplicate of #263.

## PR #714: Added autoreload functionality (2021-07, closed unmerged 2022-12)

By @Cervangirard, "Close #263 #303". Closed by Colin Fay: "We'll close this
issue for now, and work on this in a near future".

**Autoreload design.** `run_dev(autoreload = TRUE)` creates an R6
`golemLaunch` object stored in a package-level env:

- watcher: every second, on a private `later` loop, hash
  `file.info(list.files(<project>, recursive = TRUE))$mtime` with `digest`
- on hash change: `restart()` = `kill()` + `start()`
- `stop_autoreload()` kills the app and destroys the loop
- new Suggests: `R6`, `later`, `digest`, `processx`

**Background design.** `start()` runs
`processx::process$new("Rscript", c("-e", "options(shiny.launch.browser=TRUE);
golem::run_dev(file = ..., autoreload = FALSE)"), stdout = "", stderr = "",
supervise = TRUE)`: the app always runs in a child process, so the console
stays free as a side effect.

**Weaknesses found in the code.**

- watches the whole project (tests, docs, renv); the exclusion
  `pattern = "[^NAMESPACE]"` is a character class, so it excludes nothing
- every change is a full process restart: slow, and with
  `shiny.launch.browser = TRUE` each restart opens a new browser tab
- `kill()` is SIGKILL: `onStop()` never runs
- the child needs golem *installed*; it calls `golem::run_dev()`
- logs go to the parent console only; nothing is queryable later

## #896 / discussion #897: Best dev practices without autoreload? (2022-08)

**Problem.** Lack of autoreload made a user hesitant to adopt golem: "100 dead
tabs in the browser".

**Solution given** (Colin Fay): a keyboard shortcut that stops the app and
reruns `golem::run_dev()`: the RStudio addin, or a VS Code `r.runCommand`
binding. `run_dev()` saves open documents and cleans the search path, which
`shiny.autoreload` does not.

## #1145: Run the golem app as a background job (2024-06, open)

**Problem.** Keep the console free while the app runs; also get a clean
environment for the app without wiping the interactive one.

**Solutions discussed.**

- Vincent Guyader pointed to #263; Colin Fay replied that autoreload "doesn't
  free the console".
- Colin: `processx::process$new("Rscript", c("-e", "golem::run_dev()"),
  stdout = "", stderr = "")`, stop with `proc$kill()`.
- Reporter: works, but it does not show in RStudio's Background Jobs pane and
  **the browser does not open**; the URL must be copied by hand.

## #1185: golem app development in Positron (2025-01, open)

**Problem.** Opening golem apps in an external browser from Positron;
`options(shiny.launch.browser = TRUE)` in `.Rprofile` worked in RStudio but
not in Positron.

**Solutions discussed.**

- Root `app.R` (`options(golem.app.prod = FALSE); devtools::document();
  run_app()`) plus the Shiny extension with `"shiny.previewType": "external"`;
  confirmed by ArthurData (ThinkR), launched from the command palette.
- Debugging with `browser()` did not work that way; workaround: start R (or
  radian) in Positron's *terminal* and run `golem::run_dev()` there.
- 2025-08: running `run_dev()` in the Positron console still could not open an
  external browser (posit-dev/positron#8450).

## #1193: Launch in browser using run_dev() (2025-04, closed)

**Problem.** `run_dev()` opened the RStudio viewer; the user patched
`run_app()` options to force a browser.

**Solution given** (ArthurData): `options(shiny.launch.browser = TRUE)` in
`dev/run_dev.R` or in `.Rprofile`. Accepted.

## The draft branch `origin/feat-autoreload` (2026-11)

Not an upstream item, but the current local attempt:

- `use_autoreload()` writes a root `app.R` (`pkgload::load_all(); options(
  golem.app.prod = FALSE); run_app()`) and `R/_disable_autoload.R`, so
  dir-mode `runApp()` and shiny's own autoreload work
- `run_dev(autoreload, background, port)`; background apps run in
  `callr::r_bg(supervise = TRUE)`, kept in a session-local registry and
  managed with `dev_apps()` and `stop_dev_app()`

# Part 2: Evaluation against current shiny

## What changed in shiny

| Version | Change relevant here                                              |
| ------- | ----------------------------------------------------------------- |
| 0.13.0  | `shiny.autoreload` option; `session$reload()`                     |
| 0.14    | `session$allowReconnect()` (needs Shiny Server)                   |
| 1.4.0   | `shiny.autoload.r`: dir-mode apps source an adjacent `R/`         |
| 1.5.0   | golem's minimum shiny (`shiny (>= 1.5.0)` in DESCRIPTION)         |
| 1.6.0   | `devmode()`                                                       |
| 1.7.2   | `devmode(TRUE)` really enables autoreload (#3620)                 |
| 1.8.1   | no warning when `R/_disable_autoload.R` disables autoload (#3513) |
| 1.11.0  | any watched change reloads the whole app, incl. modules (#4184)   |
| 1.14.0  | `startApp()`: non-blocking in-session app with a handle (#4349)   |
| 1.15.0  | `{watcher}` required; polling watcher removed (#4403)             |

Two facts did **not** change: autoreload still needs dir-mode `runApp()`
(rstudio/shiny#3964 open), and `allowReconnect()` still does not help a local
`runApp()` after a process restart.

Since 1.11.0, a root `app.R` that calls `pkgload::load_all(); run_app()` is
re-sourced on every watched change, so the whole package reloads. This removes
the second root cause of #263. Shiny watches the app directory recursively and
filters paths with `shiny.autoreload.pattern`
(default `.*\.(r|html?|js|css|png|jpe?g|gif)$`, matched against full paths).
`app.R` is sourced before the monitor starts, so options set in `app.R` apply
(read from `shinyAppDir_appR()` source).

## Editors today

| Editor   | Runs an app via                | Console free |
| -------- | ------------------------------ | ------------ |
| RStudio  | "Run App": dir-mode `runApp()` | optional job |
| Positron | Shiny extension, console mode  | no           |
| VS Code  | Shiny extension, terminal mode | yes          |

- **RStudio** offers "Run App" for `app.R`/`ui.R`/`server.R`, with an option
  to run in a Background Job. Autoreload follows `shiny.autoreload`; the
  viewer follows `shiny.launch.browser`.
- **Positron** console mode runs `options(shiny.autoreload = TRUE);
  shiny::runApp(<dir>)`. The run button appears only for `app.R`-like files
  whose text matches a case-sensitive `\bshiny\b`; the draft branch's
  `app.R` did not match (verified locally). The viewer pane is the default.
- **VS Code** (and Positron with `shiny.r.runAppIn = "terminal"`) runs
  `Rscript runShinyApp.R <dir> <port>` in a separate process; startup errors
  come back via `SHINY_RUN_APP_STATUS_FILE` (extension 1.5.1)
  *(unverified)*.

Positron 2026.05 fixed posit-dev/positron#8450:
`positron.viewer.openLocalhostUrls = false` plus `shiny.launch.browser = TRUE`
opens an external browser *(unverified locally)*. The extension has no golem
or package-app detection; it only sees `app.R`.

## Verdict per item

| Item / approach              | Status   | Why                                         |
| ---------------------------- | -------- | ------------------------------------------- |
| #163 processx new session    | fits     | only way to free the console; log to a file |
| #163 `terminalExecute`       | obsolete | RStudio-only                                |
| #263 root `app.R`            | fits     | works fully since shiny 1.11.0              |
| #263 `entr` / pid scripts    | partial  | external tools, Unix-only, no reconnect     |
| #263 timed JS reload         | obsolete | blind; shiny reloads via websocket          |
| #263 `cachedFuncWithFile`    | obsolete | native since shiny 1.11.0                   |
| #263 `autoreload.fix`        | obsolete | unmaintained; superseded by 1.11.0          |
| #263 `watchr`                | partial  | callr restart idea valid for heavy changes  |
| #627                         | obsolete | solved by shiny 1.11.0 + `app.R`            |
| PR #714 restart-on-change    | partial  | right for DESCRIPTION/compiled code only    |
| PR #714 child-process app    | fits     | needs logs, readiness, browser, clean stop  |
| #896/#897 shortcut rerun     | fits     | fallback; the debugging path                |
| #1145 processx background    | fits     | add browser from parent, discovery, logs    |
| #1185 `app.R` + extension    | fits     | needs lowercase `shiny` in `app.R`          |
| #1193 `shiny.launch.browser` | fits     | caller session must honour it               |
| branch `use_autoreload()`    | fits     | shiny >= 1.11 only; modules stale before    |
| branch `callr` registry      | partial  | dies with the starter; session-local        |

**Bottom line.** For shiny >= 1.11 the autoreload mechanics are solved
upstream; what golem lacks is *ownership*: a uniform way to start, find,
observe, reload, and stop dev apps that does not depend on which editor (or
agent) started them. For shiny 1.5 to 1.10, golem has to bring its own reload
path.

# Part 3: Proposed architecture

## Design goals

1. One API, any front end: console, RStudio, Positron, VS Code, terminal,
   agent, CI.
2. Apps are discoverable and controllable from any R session, including
   short-lived `Rscript` calls.
3. Reload strategy is chosen per shiny version and per kind of change, behind
   one switch.
4. Works down to golem's floor (shiny 1.5.0); gets better on newer shiny.
5. Machine-readable state for agents, short human messages for people.
6. No editor is required; editor support is an adapter.

## Layers

```
 front ends     console | RStudio addin/job | Positron/VS Code run button | Rscript | agent
                   |               |                      |                     |
 L3 control API    app_start() app_list() app_status() app_logs() app_wait_ready()
 (any session)     app_reload() app_restart() app_stop() app_browse()
                   |  reads/writes
 L2 registry       <cache>/golem/apps/<id>/  app.json  events.jsonl  console.log  control
                   |  spawns (detached)              ^ writes
 L1 launcher       per app: owns port + registry entry, restarts the worker,
 (Rscript)         watches restart-class files, applies stop/restart requests
                   |  spawns / restarts
 L0 worker         loads the package, serves the app, applies the reload strategy
 (Rscript or       in-process, reports events, serves the dev reconnect script
  current session)
```

`<cache>` is `tools::R_user_dir("golem", "cache")`.

### L0 worker: one app process

Runs the app and owns in-process reloading. The same worker code runs in
three hosts:

| Host       | When                                     | Console free | `browser()` |
| ---------- | ---------------------------------------- | ------------ | ----------- |
| foreground | `run_dev()` today, debugging             | no           | yes         |
| in-session | `shiny::startApp()`, shiny >= 1.14       | yes          | yes         |
| background | detached `Rscript` started by a launcher | yes          | no          |

Every worker:

- loads the package with `pkgload::load_all()` (dev) or `library()`
- writes events (`started`, `reloaded`, `reload_failed`, `error`, `stopped`)
  as JSON lines, from shiny hooks (`onStart`, `onStop`, error options)
- injects a tiny dev-only script (an `htmlDependency`) that, on
  `shiny:disconnected`, polls the app URL and reloads the page once the
  server answers again; this replaces `allowReconnect()` for local apps and
  fixes the "new tab per restart" problem of PR #714

### L1 launcher: one per background app

A small detached R process (no shiny loaded) that:

- picks and holds the port, writes `app.json`
  (id, project path, port, url, pids, mode, strategy, shiny version)
- spawns the worker and restarts it on exit code "restart" or on a
  restart-class file change (see the router below)
- polls the `control` file (`stop`, `restart`, `reload`) so the API works
  without signals on Windows
- exits when asked, when the project folder disappears, or after an optional
  idle timeout / when a watched parent pid dies (opt-in supervision)

Splitting launcher and worker means a crashing or restarting app never loses
its registry entry, port, or log.

### L2 registry: plain files

| File           | Content                                         | Writer           |
| -------------- | ----------------------------------------------- | ---------------- |
| `app.json`     | static facts: id, path, port, url, pids, mode   | launcher         |
| `events.jsonl` | one line per state change, with time and detail | worker, launcher |
| `console.log`  | worker stdout/stderr                            | worker           |
| `control`      | last requested action                           | control API      |

Files keep it dependency-free, inspectable by humans, and readable by
non-R tools (an editor extension could read them too). Liveness is checked by
pid plus a port probe, so stale entries are pruned instead of trusted.

### L3 control API: what users and agents call

| Function                              | Returns                                                             |
| ------------------------------------- | ------------------------------------------------------------------- |
| `app_start(path, mode, reload, port)` | `golem_app` handle; prints one line: url, mode, strategy            |
| `app_list(all_projects = FALSE)`      | data frame: id, project, url, status, strategy, reloads, last error |
| `app_status(id)`                      | starting / running / reloading / restarting / crashed / stopped     |
| `app_logs(id, n = 50)`                | last lines of `console.log`                                         |
| `app_events(id, since)`               | parsed `events.jsonl` (for agents)                                  |
| `app_wait_ready(id, timeout)`         | waits until HTTP 200 or a failure event; errors on timeout          |
| `app_reload(id)` / `app_restart(id)`  | in-process reload / new worker process                              |
| `app_stop(id = NULL)`                 | graceful stop (interrupt, wait, kill); `NULL` = this project        |
| `app_browse(id)`                      | opens the url using the caller's viewer policy                      |

`run_dev()` stays as the friendly entry point and maps onto this API
(`run_dev(background = TRUE)` = `app_start(mode = "background")`). Every
function returns data; messages are cli one-liners on state changes only, and
respect `golem.quiet`.

## Reload strategy router

Two questions decide how a change is applied: *which shiny is installed* and
*what changed*.

### Strategies

| Strategy        | Shiny     | One-line mechanism                               |
| --------------- | --------- | ------------------------------------------------ |
| S1 shiny-native | >= 1.11.0 | shiny watches; `app.R` re-sourced                |
| S2 golem-hot    | >= 1.5.0  | golem watches; `load_all()` + `session$reload()` |
| S3 restart      | any       | new worker on the same port                      |
| S4 manual       | any       | `app_reload()` / `app_restart()` / shortcut      |

- **S1**: dir-mode `runApp()` on the project; the root `app.R` runs
  `load_all()` + `run_app()`; shiny's monitor re-sources it on change.
- **S2**: the worker serves a proxy app object. On change, golem's watcher runs
  `load_all()`, rebuilds the app via `run_app()`, and calls `session$reload()`
  on every open session (tracked by wrapping the server function).
- **S3**: the launcher starts a fresh worker on the same port; the dev
  reconnect script reloads the page once the server answers.
- **S4**: no watcher at all; the user or the editor triggers reloads.

S2 copies shiny's own trick for `app.R` apps (`shinyAppDir_appR()` delegates
`httpHandler` and `serverFuncSource` to a rebuildable app object), so it does
not need a root `app.R` and works with golem's `run_app()` object. It relies
on the `shiny.appobj` fields, which are internal; that is its main risk and
needs a version test matrix. Its watcher is `{watcher}` when installed,
otherwise a `later` poll of file mtimes every 500 ms (cheap for `R/` and
`inst/` only).

### Routing table

| Change                                           | Shiny >= 1.11 | Shiny 1.5 to 1.10 |
| ------------------------------------------------ | ------------- | ----------------- |
| `R/*.R`, `inst/app/**`                           | S1 or S2      | S2                |
| `inst/golem-config.yml`                          | S1 or S2      | S2                |
| `DESCRIPTION`, `NAMESPACE`                       | S3            | S3                |
| `src/`, `.Renviron`, `.Rprofile`                 | S3            | S3                |
| `tests/`, `dev/`, `docs/`, `renv/`, `vignettes/` | ignored       | ignored           |

If `load_all()` fails during a reload, the worker keeps serving the old app,
emits `reload_failed`, and retries on the next save.

`reload = "auto"` picks S1 when shiny >= 1.11 and a golem-generated `app.R`
exists, else S2, and escalates to S3 per the table. Users can force
`reload = "native" | "hot" | "restart" | "off"`.

### What this gives older shiny versions

| Shiny        | Without this design         | With this design                    |
| ------------ | --------------------------- | ----------------------------------- |
| 1.5 to 1.10  | page reloads, modules stale | S2 hot reload, S3 for heavy changes |
| 1.11 to 1.13 | works via root `app.R`      | S1 or S2; background via launcher   |
| 1.14         | as above, plus `startApp()` | adds the in-session host            |
| 1.15+        | as above, watcher built in  | same; S2 reuses the watcher         |

(Shiny before 1.5 is below golem's floor and out of scope.)

## Process model: independent, not supervised

Apps run in **detached** processes that survive the session that started them:

- agents often run each step as a fresh `Rscript`; a supervised child would
  die immediately
- restarting the R session in an IDE should not kill a running app unless the
  user wants that
- the registry makes independent apps visible and stoppable from anywhere

Costs and mitigations:

| Risk                        | Mitigation                                                  |
| --------------------------- | ----------------------------------------------------------- |
| orphaned apps holding ports | `app_list()` prunes; `app_stop()` per project; idle timeout |
| forgotten apps              | `app_start()` warns about an existing app                   |
| detaching differs per OS    | see note below *(verify per OS)*                            |
| users wanting auto-cleanup  | `supervise = TRUE`: launcher exits with the caller          |

Detaching needs processx `cleanup = FALSE`, its own process group on Unix
(survive a closed terminal), and `DETACHED_PROCESS` on Windows.

## Dependencies

Everything stays in Suggests and is checked at call time, following golem's
`bootstrap_*` pattern: `processx` or `callr` (process start), `later`
(already a shiny dependency, for the polling watcher), `watcher` (optional
before shiny 1.15), `jsonlite` (registry; or write JSON by hand). `R6` is not
needed; a classed list is enough for the handle.

## Phased delivery

| Phase | Content                                                                                                              | Value                                              |
| ----- | -------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------- |
| 1     | `use_autoreload()` (S1) + fixes from the draft branch                                                                | closes #263 for shiny >= 1.11; #1185               |
| 2     | worker with dev reconnect script, events, foreground + background hosts; registry; `app_start/list/status/logs/stop` | closes #1145; agent-ready                          |
| 3     | launcher with S3 restart and control file                                                                            | DESCRIPTION/compiled-code changes; robust restarts |
| 4     | S2 hot reload for shiny 1.5 to 1.10; `startApp()` host                                                               | old-shiny users; console-free debugging            |
| 5     | editor adapters (below)                                                                                              | polish                                             |

Phase 1 is shippable alone. Phases 2 and 3 are the foundation; 4 and 5 build
on it without changing the API.

# Part 4: The editor boundary

## Why it feels editor-bound today

Every working path in the issues rides on an editor feature: RStudio's "Run
App" and Background Jobs, the Shiny extension in Positron/VS Code, the
RStudio viewer, `rstudioapi::terminalExecute()`. Each editor solves *process,
reload, and display* in its own way, so golem's behaviour depends on where the
user clicked.

## Proposed boundary

> **golem owns the process and the reload. The editor owns the pixels and the
> keys.**

| Concern                             | Owner       | Interface                       |
| ----------------------------------- | ----------- | ------------------------------- |
| start, stop, restart app processes  | golem       | L3 API                          |
| ports and conflicts                 | golem       | registry                        |
| how to reload (S1 to S4)            | golem       | router                          |
| file watching                       | golem/shiny | never the editor                |
| logs, events, readiness, errors     | golem       | registry files + API            |
| browser reconnect after restart     | golem       | dev reconnect script            |
| where the URL is shown              | editor      | caller's `shiny.launch.browser` |
| buttons, shortcuts, command palette | editor      | call the L3 API or run `app.R`  |
| saving files before a reload        | editor      | `rstudioapi::documentSaveAll()` |
| debugger UI (`browser()`)           | editor      | foreground or in-session host   |

Rules that keep the boundary clean:

1. **The worker never contains editor code.** It only serves the app and
   writes events. Display decisions happen in the session that asked for the
   app, which is the one the editor controls.
2. **Editors are thin clients.** An editor run button either runs `app.R`
   (which golem generates and which routes through the same worker code), or
   calls `golem::app_start()`. Both end in the same registry entry.
3. **Adapters are optional and replaceable.** RStudio (`rstudioapi` viewer,
   jobs), Positron and VS Code (documented settings, `app.R` entry) live in
   Suggests or in documentation. Removing an adapter degrades the display,
   never the process or the reload.
4. **The registry is the public contract.** Because it is plain files, an
   editor extension or an agent can read app state without loading golem.

## The `app.R` question

`app.R` is the only hook all three editors share, so golem should keep
generating it, but make it a thin entry into golem rather than a place for
logic:

```r
# shiny autoreload entry point for development; see ?golem::use_autoreload
pkgload::load_all(export_all = FALSE, helpers = FALSE, attach_testthat = FALSE)
options(golem.app.prod = FALSE)
run_app()
```

On shiny >= 1.11 this is S1 when an editor runs it. A later version can call a
golem entry function instead, so editor-launched apps also register
themselves and get events and the reconnect script. Conflict to resolve: the
deployment `app.R` from `add_positconnect_file()` runs in production mode;
golem should either detect it or use a differently named dev entry for golem's
own launcher and keep `app.R` for editors.

## Open questions

1. Is a process manager in scope for golem upstream, or should it be a small
   companion package that golem lists in Suggests? (PR #714 was closed partly
   over scope.)
2. S2 depends on internal `shiny.appobj` fields: acceptable with a CI matrix
   across shiny 1.5 to current, or keep old-shiny support restart-only (S3)?
3. One app per project by default, or allow several (different ports) as the
   draft branch does?
4. Should editor-launched apps (Run button on `app.R`) register in the
   registry, or stay outside golem's view?

# Appendix: sources

- golem issues: <https://github.com/ThinkR-open/golem/issues/163>,
  [#263](https://github.com/ThinkR-open/golem/issues/263),
  [#627](https://github.com/ThinkR-open/golem/issues/627),
  [#896](https://github.com/ThinkR-open/golem/issues/896),
  [discussion #897](https://github.com/ThinkR-open/golem/discussions/897),
  [#1145](https://github.com/ThinkR-open/golem/issues/1145),
  [#1185](https://github.com/ThinkR-open/golem/issues/1185),
  [#1193](https://github.com/ThinkR-open/golem/issues/1193)
- golem PR: <https://github.com/ThinkR-open/golem/pull/714>
- shiny: [#2711](https://github.com/rstudio/shiny/issues/2711),
  [#3964](https://github.com/rstudio/shiny/issues/3964), NEWS of shiny 1.15.0
  (installed copy), `shiny:::initAutoReloadMonitor()` and
  `shiny:::shinyAppDir_appR()` source
- Positron / Shiny extension: <https://github.com/posit-dev/shiny-vscode>,
  <https://github.com/posit-dev/positron/issues/8450> *(via web review)*
- community packages: `autoreload.fix`, `tomjemmett/watchr`, `TileDB-Inc/shinybg`
- draft branch: `origin/feat-autoreload` at `e54d8472`
