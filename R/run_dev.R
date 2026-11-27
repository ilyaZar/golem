#' Run the `dev/run_dev.R` file
#'
#' The default `file="dev/run_dev.R"` launches your `{golem}` app with a bunch
#' of useful options. The file content can be customized and `file`-name and
#' path changed as long as the argument combination of `file` and `pkg` are
#' supplied correctly: the `file`-path is a relative path to a `{golem}`-package
#' root `pkg`. An error is thrown if `pkg/file` cannot be found.
#'
#' The function `run_dev()` is typically used to launch a shiny app by sourcing
#' the content of an appropriate `run_dev`-file. Carefully read the content of
#' `dev/run_dev.R` when creating your custom `run_dev`-file. It has already
#' many useful settings including a switch between production/development,
#' reloading the package in a clean `R` environment before running the app etc.
#'
#' With `autoreload = TRUE` or `background = TRUE`, `run_dev()` starts the app
#' directly instead of sourcing `file`:
#'
#' - `autoreload = TRUE` runs the app through the root `app.R` created by
#'   [use_autoreload()] with Shiny autoreload, so every saved change reloads
#'   the package and connected browsers. This needs `{shiny}` 1.11.0 or newer.
#' - `background = TRUE` runs the app in a separate R process, keeping this
#'   session free. Several apps can run at once on different ports; list them
#'   with [dev_apps()] and stop them with [stop_dev_app()].
#'
#' @param file String with (relative) file path to a `run_dev.R`-file
#' @param install_required_packages Boolean; if `TRUE` install the packages
#'     used in `run_dev.R`-file
#' @param save_all Boolean; if `TRUE` saves all open files before sourcing
#'     `file`
#' @param autoreload Boolean; if `TRUE` run the app through `app.R` with Shiny
#'     autoreload. See [use_autoreload()].
#' @param background Boolean; if `TRUE` run the app in a background R process
#'     and return that process invisibly.
#' @param port Port for the app. Defaults to the `shiny.port` option, else a
#'     random free port.
#' @inheritParams add_module
#'
#' @export
#'
#' @return pure side-effect function; returns invisibly. With
#'     `background = TRUE`, the background process.
run_dev <- function(
	file = "dev/run_dev.R",
	golem_wd = get_golem_wd(),
	save_all = TRUE,
	install_required_packages = TRUE,
	autoreload = FALSE,
	background = FALSE,
	port = getOption(
		"shiny.port",
		httpuv::randomPort()
	),
	pkg
) {
	signal_arg_is_deprecated(
		pkg,
		fun = as.character(
			sys.call()[[1]]
		),
		"pkg"
	)
	if (save_all) {
		if (
			rlang::is_installed(
				"rstudioapi"
			) &&
				rstudioapi::isAvailable() &&
				rstudioapi::hasFun(
					"documentSaveAll"
				)
		) {
			rstudioapi::documentSaveAll()
		}
	}

	if (autoreload || background) {
		if (
			autoreload &&
				!file.exists(
					file.path(
						golem_wd,
						"app.R"
					)
				)
		) {
			stop(
				"Autoreload runs the app through app.R; create it with golem::use_autoreload()."
			)
		}
		if (background) {
			return(
				golem_dev_start(
					golem_wd = golem_wd,
					port = port,
					autoreload = autoreload
				)
			)
		}
		return(
			golem_dev_launch(
				golem_wd = golem_wd,
				port = port,
				autoreload = autoreload,
				launch.browser = getOption(
					"shiny.launch.browser",
					interactive()
				)
			)
		)
	}

	# We'll look for the run_dev script in the current dir
	try_dev <- file.path(
		golem_wd,
		file
	)

	# Stop if it doesn't exists
	if (
		file.exists(
			try_dev
		)
	) {
		run_dev_lines <- readLines(
			try_dev
		)
	} else {
		stop(
			"Unable to locate the run_dev-file passed via the 'file' argument."
		)
	}

	if (install_required_packages) {
		install_dev_deps(
			"attachment",
			force_install = install_required_packages
		)
		to_install <- attachment::att_from_rscript(
			path = try_dev
		)
		install_dev_deps(
			dev_deps = to_install,
			force_install = install_required_packages
		)
	}

	eval(
		parse(
			text = run_dev_lines
		)
	)
}
