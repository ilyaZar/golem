# Apps started by run_dev(background = TRUE), keyed by port.
golem_dev_apps <- new.env(
	parent = emptyenv()
)

# Runs inside the app process, so it may only use base R and package calls.
golem_dev_launch <- function(
	golem_wd,
	port,
	autoreload,
	launch.browser
) {
	if (autoreload) {
		options(
			shiny.autoreload = TRUE,
			shiny.autoload.r = FALSE
		)
		return(
			shiny::runApp(
				golem_wd,
				port = port,
				launch.browser = launch.browser
			)
		)
	}
	pkgload::load_all(
		golem_wd,
		export_all = FALSE,
		helpers = FALSE,
		attach_testthat = FALSE,
		quiet = TRUE
	)
	options(
		golem.app.prod = FALSE
	)
	shiny::runApp(
		run_app(),
		port = port,
		launch.browser = launch.browser
	)
}

golem_dev_start <- function(
	golem_wd,
	port,
	autoreload,
	timeout = 60
) {
	rlang::check_installed(
		"callr",
		reason = "to run the app in the background."
	)
	key <- as.character(
		port
	)
	running <- golem_dev_apps[[key]]
	if (
		!is.null(
			running
		) &&
			running$process$is_alive()
	) {
		stop(
			"A background app already runs on port ",
			port,
			"; stop it with golem::stop_dev_app(",
			port,
			")."
		)
	}

	log <- tempfile(
		"golem-dev-",
		fileext = ".log"
	)
	process <- callr::r_bg(
		golem_dev_launch,
		args = list(
			golem_wd = normalizePath(
				golem_wd
			),
			port = port,
			autoreload = autoreload,
			launch.browser = FALSE
		),
		stdout = log,
		stderr = "2>&1",
		supervise = TRUE,
		wd = normalizePath(
			golem_wd
		)
	)
	url <- paste0(
		"http://127.0.0.1:",
		port
	)
	golem_dev_apps[[key]] <- list(
		process = process,
		url = url,
		golem_wd = normalizePath(
			golem_wd
		),
		autoreload = autoreload,
		log = log
	)

	deadline <- Sys.time() + timeout
	while (
		process$is_alive() &&
			Sys.time() < deadline &&
			!any(
				grepl(
					"Listening on",
					readLines(
						log,
						warn = FALSE
					),
					fixed = TRUE
				)
			)
	) {
		Sys.sleep(
			0.2
		)
	}
	if (!process$is_alive()) {
		stop(
			"The background app stopped while starting:\n",
			paste(
				readLines(
					log,
					warn = FALSE
				),
				collapse = "\n"
			)
		)
	}
	cli_alert_success(
		paste0(
			"App running in the background at ",
			url,
			if (autoreload) " with autoreload",
			"; see golem::dev_apps()"
		)
	)
	return(
		invisible(
			process
		)
	)
}

#' List and stop background development apps
#'
#' `dev_apps()` lists the apps started with `run_dev(background = TRUE)` in
#' this R session: their port, URL, package path, autoreload mode, whether the
#' process is alive, its process ID, and the log file holding its console
#' output. `stop_dev_app()` stops one app by port, or all of them.
#'
#' Background apps are child processes of this R session and end with it.
#'
#' @param port Port of the app to stop; `NULL` stops every background app.
#'
#' @export
#' @rdname dev_apps
#'
#' @return `dev_apps()` returns a data frame with one row per app.
#'     `stop_dev_app()` returns the stopped ports, invisibly.
dev_apps <- function() {
	apps <- mget(
		sort(
			ls(
				golem_dev_apps
			)
		),
		envir = golem_dev_apps
	)
	data.frame(
		port = as.integer(
			names(
				apps
			)
		),
		url = vapply(
			apps,
			`[[`,
			character(1),
			"url"
		),
		golem_wd = vapply(
			apps,
			`[[`,
			character(1),
			"golem_wd"
		),
		autoreload = vapply(
			apps,
			`[[`,
			logical(1),
			"autoreload"
		),
		alive = vapply(
			apps,
			function(app) {
				app$process$is_alive()
			},
			logical(1)
		),
		pid = vapply(
			apps,
			function(app) {
				app$process$get_pid()
			},
			integer(1)
		),
		log = vapply(
			apps,
			`[[`,
			character(1),
			"log"
		),
		row.names = NULL,
		stringsAsFactors = FALSE
	)
}

#' @export
#' @rdname dev_apps
stop_dev_app <- function(
	port = NULL
) {
	ports <- if (
		is.null(
			port
		)
	) {
		ls(
			golem_dev_apps
		)
	} else {
		as.character(
			port
		)
	}
	unknown <- setdiff(
		ports,
		ls(
			golem_dev_apps
		)
	)
	if (length(unknown)) {
		stop(
			"No background app runs on port ",
			paste(
				unknown,
				collapse = ", "
			),
			"."
		)
	}
	for (key in ports) {
		golem_dev_apps[[key]]$process$kill()
		rm(
			list = key,
			envir = golem_dev_apps
		)
	}
	return(
		invisible(
			as.integer(
				ports
			)
		)
	)
}
