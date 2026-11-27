#' Set up a `{golem}` app for Shiny autoreload
#'
#' Shiny only watches files for apps run from a directory. This creates an
#' `app.R` at the package root that loads the package with
#' `pkgload::load_all()` and calls `run_app()`, and the
#' `R/_disable_autoload.R` file from [disable_autoload()], which stops Shiny
#' from sourcing the package's `R/` files on its own. `app.R` is added to
#' `.Rbuildignore`.
#'
#' With both files in place, `run_dev(autoreload = TRUE)` and the Shiny run
#' buttons of Positron and VS Code reload the app on every saved change.
#' RStudio's "Run App" reloads once `options(shiny.autoreload = TRUE)` is set.
#' Package-app reload needs `{shiny}` 1.11.0 or newer.
#'
#' Existing files are kept. An `app.R` created by [add_positconnect_file()]
#' runs the app in production mode.
#'
#' @inheritParams add_module
#'
#' @export
#'
#' @examples
#' if (interactive()) {
#'   use_autoreload()
#' }
#' @return The path to `app.R`, invisibly.
use_autoreload <- function(
	golem_wd = get_golem_wd()
) {
	app_file <- fs_path(
		golem_wd,
		"app.R"
	)
	if (
		fs_file_exists(
			app_file
		)
	) {
		cli_alert_info(
			"app.R already exists, skipping its creation."
		)
	} else {
		write(
			c(
				"# Development entry point for Shiny autoreload; see ?golem::use_autoreload",
				"pkgload::load_all(export_all = FALSE, helpers = FALSE, attach_testthat = FALSE)",
				"options(golem.app.prod = FALSE)",
				"run_app()"
			),
			app_file
		)
		cli_alert_success(
			"Created app.R"
		)
	}

	disable_autoload(
		golem_wd = golem_wd
	)

	check_usethis_installed(
		reason = "to ignore app.R in the build."
	)
	usethis::with_project(
		golem_wd,
		usethis::use_build_ignore(
			"app.R"
		),
		quiet = TRUE
	)

	return(
		invisible(
			app_file
		)
	)
}
