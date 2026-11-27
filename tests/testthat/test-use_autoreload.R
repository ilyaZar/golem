test_that("use_autoreload creates app.R, the autoload marker, and a build ignore", {
	run_quietly_in_a_dummy_golem({
		use_autoreload()
		expect_exists(
			"app.R"
		)
		expect_exists(
			file.path(
				"R",
				"_disable_autoload.R"
			)
		)
		expect_true(
			"^app\\.R$" %in% readLines(".Rbuildignore")
		)
		expect_true(
			"run_app()" %in% readLines("app.R")
		)

		write(
			"custom()",
			"app.R"
		)
		use_autoreload()
		expect_equal(
			readLines("app.R"),
			"custom()"
		)
		expect_equal(
			sum(readLines(".Rbuildignore") == "^app\\.R$"),
			1
		)
	})
})

test_that("run_dev(autoreload = TRUE) requires app.R", {
	run_quietly_in_a_dummy_golem({
		expect_error(
			run_dev(
				golem_wd = ".",
				save_all = FALSE,
				autoreload = TRUE
			),
			"use_autoreload"
		)
	})
})

test_that("background apps start, reload, are listed, and stop", {
	skip_on_cran()
	skip_if_not_installed("callr")
	skip_if_not(
		packageVersion("shiny") >= "1.11.0",
		"package-app reload needs shiny 1.11.0"
	)

	dummy_golem <- create_dummy_golem()
	on.exit(
		{
			try(
				stop_dev_app(),
				silent = TRUE
			)
			unlink(
				dummy_golem,
				recursive = TRUE,
				force = TRUE
			)
		},
		add = TRUE
	)
	ui_file <- file.path(
		dummy_golem,
		"R",
		"app_ui.R"
	)
	ui <- readLines(ui_file)
	writeLines(
		sub(
			"golem::golem_welcome_page\\(\\).*$",
			'h1("RELOAD_ONE")',
			ui
		),
		ui_file
	)
	capture.output(
		suppressMessages(
			use_autoreload(
				golem_wd = dummy_golem
			)
		)
	)

	port <- httpuv::randomPort()
	page <- function() {
		paste(
			readLines(
				paste0(
					"http://127.0.0.1:",
					port
				),
				warn = FALSE
			),
			collapse = "\n"
		)
	}
	suppressMessages(
		run_dev(
			golem_wd = dummy_golem,
			save_all = FALSE,
			autoreload = TRUE,
			background = TRUE,
			port = port
		)
	)

	apps <- dev_apps()
	expect_equal(
		apps$port,
		port
	)
	expect_true(
		apps$alive
	)
	expect_true(
		apps$autoreload
	)
	expect_match(
		page(),
		"RELOAD_ONE"
	)

	writeLines(
		sub(
			"RELOAD_ONE",
			"RELOAD_TWO",
			readLines(ui_file)
		),
		ui_file
	)
	deadline <- Sys.time() + 10
	while (
		!grepl(
			"RELOAD_TWO",
			page()
		) &&
			Sys.time() < deadline
	) {
		Sys.sleep(
			0.25
		)
	}
	expect_match(
		page(),
		"RELOAD_TWO"
	)

	expect_error(
		run_dev(
			golem_wd = dummy_golem,
			save_all = FALSE,
			background = TRUE,
			port = port
		),
		"already runs"
	)
	expect_equal(
		stop_dev_app(
			port
		),
		port
	)
	expect_equal(
		nrow(
			dev_apps()
		),
		0
	)
	expect_error(
		stop_dev_app(
			port
		),
		"No background app"
	)
})
