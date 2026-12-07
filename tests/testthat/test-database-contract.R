test_that("schema creates the designed objects and warm singleton", {
  connection <- new_test_database()
  on.exit(db_disconnect(connection), add = TRUE)

  contract <- database_contract_summary(connection)

  expect_setequal(
    contract$objects$table_name,
    c(
      "app_settings",
      "clothing_items",
      "outfits",
      "recommendations",
      "wear_history"
    )
  )
  expect_equal(contract$settings$settings_id, "singleton")
  expect_equal(contract$settings$weather_mode, "warm")
  expect_true(is.na(contract$settings$active_recommendation_id))
  expect_equal(contract$settings$state_version, 0)

  expect_true("worn_on" %in% contract$recommendation_columns)
  expect_false("resolved_at" %in% contract$recommendation_columns)
})

test_that("application database target defaults locally and validates overrides", {
  variable_name <- "CLOTHES_APP_DATABASE_TARGET"
  prior_target <- Sys.getenv(variable_name, unset = NA_character_)
  on.exit({
    if (is.na(prior_target)) {
      Sys.unsetenv(variable_name)
    } else {
      do.call(Sys.setenv, setNames(list(prior_target), variable_name))
    }
  }, add = TRUE)

  Sys.unsetenv(variable_name)
  expect_equal(app_database_target(), "local")

  do.call(Sys.setenv, setNames(list("motherduck"), variable_name))
  expect_equal(app_database_target(), "motherduck")

  do.call(Sys.setenv, setNames(list("remote"), variable_name))
  expect_error(app_database_target(), "must be local or motherduck")
})

test_that("configuration requires one nonnegative integer cooldown", {
  expect_silent(validate_config(clothes_app_config))

  invalid_cooldowns <- list(-1L, 6, NA_integer_, c(5L, 6L))

  purrr::walk(
    invalid_cooldowns,
    function(cooldown) {
      config <- clothes_app_config
      config$recommendation_cooldown <- cooldown
      expect_error(
        validate_config(config),
        "Recommendation cooldown must be one nonnegative integer."
      )
    }
  )
})

test_that("application connector opens the configured local database", {
  database_path <- tempfile(fileext = ".duckdb")
  on.exit(unlink(database_path), add = TRUE)
  config <- clothes_app_config
  config$local_database_path <- database_path

  connection <- db_connect_app(config, target = "local")
  on.exit(db_disconnect(connection), add = TRUE)

  expect_true(DBI::dbIsValid(connection))
  expect_true(file.exists(database_path))
})

test_that("schema constraints reject invalid controlled values", {
  connection <- new_test_database()
  on.exit(db_disconnect(connection), add = TRUE)

  expect_error(
    DBI::dbExecute(
      connection,
      paste(
        "INSERT INTO clothes_app.clothing_items",
        "(item_id, item_name, category, color, season, img_url, active, catalog_publication_id)",
        "VALUES ('bad-item', 'Bad Item', 'hat', 'black', 'all', 'https://example.com/item.png', TRUE, 'publication-one')"
      )
    ),
    "CHECK constraint"
  )

  expect_error(
    DBI::dbExecute(
      connection,
      "UPDATE clothes_app.app_settings SET weather_mode = 'mild' WHERE settings_id = 'singleton'"
    ),
    "CHECK constraint"
  )

  seed_test_catalog(connection)

  expect_error(
    DBI::dbExecute(
      connection,
      paste(
        "INSERT INTO clothes_app.outfits",
        "(outfit_id, top_item_id, bottom_item_id, shoes_item_id, is_compatible, exclusion_reason, catalog_publication_id)",
        "VALUES",
        "('duplicate-outfit', 'top_one', 'bottom_one', 'shoes_one', TRUE, NULL, 'publication-one')"
      )
    ),
    "[Dd]uplicate key"
  )

  expect_error(
    DBI::dbExecute(
      connection,
      paste(
        "INSERT INTO clothes_app.recommendations",
        "(recommendation_id, selection_cycle_id, outfit_id, catalog_publication_id, weather_mode, effective_cooldown, status, worn_on, top_item_name, top_img_url, bottom_item_name, bottom_img_url, shoes_item_name, shoes_img_url)",
        "VALUES",
        "('invalid-active', 'cycle-one', 'top_one--bottom_one--shoes_one', 'publication-one', 'warm', 5, 'active', DATE '2026-08-03', 'Top One', 'https://example.com/top.png', 'Bottom One', 'https://example.com/bottom.png', 'Shoes One', 'https://example.com/shoes.png')"
      )
    ),
    "CHECK constraint"
  )
})

test_that("wear history is derived from worn recommendation snapshots", {
  connection <- new_test_database()
  on.exit(db_disconnect(connection), add = TRUE)
  seed_test_catalog(connection)

  DBI::dbExecute(
      connection,
      paste(
        "INSERT INTO clothes_app.recommendations",
        "(recommendation_id, selection_cycle_id, outfit_id, catalog_publication_id, weather_mode, effective_cooldown, status, created_at, worn_on, top_item_name, top_img_url, bottom_item_name, bottom_img_url, shoes_item_name, shoes_img_url)",
        "VALUES",
        "('recommendation-one', 'cycle-one', 'top_one--bottom_one--shoes_one', 'publication-one', 'warm', 5, 'worn', TIMESTAMPTZ '2026-08-03 15:00:00+00', DATE '2026-08-02', 'Top Snapshot', 'https://example.com/top-snapshot.png', 'Bottom Snapshot', 'https://example.com/bottom-snapshot.png', 'Shoes Snapshot', 'https://example.com/shoes-snapshot.png')"
      )
    )

  history <- DBI::dbGetQuery(
    connection,
    "SELECT * FROM clothes_app.wear_history"
  )

  expect_equal(nrow(history), 1L)
  expect_equal(history$top_item_name, "Top Snapshot")
  expect_equal(history$bottom_item_name, "Bottom Snapshot")
  expect_equal(history$shoes_item_name, "Shoes Snapshot")
  expect_equal(as.character(history$worn_on), "2026-08-02")
})

test_that("reinitialization preserves settings and recommendation history", {
  connection <- new_test_database()
  on.exit(db_disconnect(connection), add = TRUE)
  seed_test_catalog(connection)

  DBI::dbExecute(
    connection,
    paste(
      "UPDATE clothes_app.app_settings",
      "SET weather_mode = 'cold', state_version = 7",
      "WHERE settings_id = 'singleton'"
    )
  )

  DBI::dbExecute(
      connection,
      paste(
        "INSERT INTO clothes_app.recommendations",
        "(recommendation_id, selection_cycle_id, outfit_id, catalog_publication_id, weather_mode, effective_cooldown, status, worn_on, top_item_name, top_img_url, bottom_item_name, bottom_img_url, shoes_item_name, shoes_img_url)",
        "VALUES",
        "('recommendation-one', 'cycle-one', 'top_one--bottom_one--shoes_one', 'publication-one', 'cold', 5, 'worn', DATE '2026-08-03', 'Top One', 'https://example.com/top.png', 'Bottom One', 'https://example.com/bottom.png', 'Shoes One', 'https://example.com/shoes.png')"
      )
    )

  initialize_database_schema(
    connection,
    file.path(project_root, "db", "schema.sql")
  )

  contract <- database_contract_summary(connection)
  recommendation_count <- DBI::dbGetQuery(
    connection,
    "SELECT count(*) AS n FROM clothes_app.recommendations"
  )

  expect_equal(contract$settings$weather_mode, "cold")
  expect_equal(contract$settings$state_version, 7)
  expect_equal(recommendation_count$n, 1)
})

test_that("schema migration preserves history as Pacific wear dates", {
  connection <- new_legacy_test_database()
  on.exit(db_disconnect(connection), add = TRUE)

  schema_path <- file.path(project_root, "db", "schema.sql")
  seed_test_catalog(connection)
  DBI::dbExecute(
    connection,
    paste(
      "INSERT INTO clothes_app.recommendations",
      "(recommendation_id, selection_cycle_id, outfit_id,",
      "catalog_publication_id, weather_mode, effective_cooldown, status,",
      "created_at, resolved_at, top_item_name, top_img_url,",
      "bottom_item_name, bottom_img_url, shoes_item_name, shoes_img_url)",
      "VALUES",
      "('worn-before-migration', 'cycle-one',",
      "'top_one--bottom_one--shoes_one', 'publication-one', 'warm', 5,",
      "'worn', TIMESTAMPTZ '2026-08-03 15:00:00+00',",
      "TIMESTAMPTZ '2026-08-04 06:30:00+00',",
      "'Top One', 'https://example.com/top.png',",
      "'Bottom One', 'https://example.com/bottom.png',",
      "'Shoes One', 'https://example.com/shoes.png')"
    )
  )
  DBI::dbExecute(
    connection,
    paste(
      "INSERT INTO clothes_app.recommendations",
      "(recommendation_id, selection_cycle_id, outfit_id,",
      "catalog_publication_id, weather_mode, effective_cooldown, status,",
      "created_at, resolved_at, top_item_name, top_img_url,",
      "bottom_item_name, bottom_img_url, shoes_item_name, shoes_img_url)",
      "VALUES",
      "('active-before-migration', 'cycle-two',",
      "'top_one--bottom_one--shoes_one', 'publication-one', 'cold', 5,",
      "'active', TIMESTAMPTZ '2026-08-04 15:00:00+00', NULL,",
      "'Top One', 'https://example.com/top.png',",
      "'Bottom One', 'https://example.com/bottom.png',",
      "'Shoes One', 'https://example.com/shoes.png')"
    )
  )
  DBI::dbExecute(
    connection,
    paste(
      "UPDATE clothes_app.app_settings",
      "SET weather_mode = 'cold',",
      "active_recommendation_id = 'active-before-migration',",
      "state_version = 4"
    )
  )

  initialize_database_schema(connection, schema_path)
  initialize_database_schema(connection, schema_path)

  columns <- database_column_names(connection, "recommendations")
  migrated <- DBI::dbGetQuery(
    connection,
    paste(
      "SELECT status, worn_on",
      "FROM clothes_app.recommendations",
      "WHERE recommendation_id = 'worn-before-migration'"
    )
  )
  settings <- DBI::dbGetQuery(
    connection,
    paste(
      "SELECT weather_mode, active_recommendation_id, state_version",
      "FROM clothes_app.app_settings"
    )
  )
  active <- DBI::dbGetQuery(
    connection,
    paste(
      "SELECT status, worn_on",
      "FROM clothes_app.recommendations",
      "WHERE recommendation_id = 'active-before-migration'"
    )
  )

  expect_true("worn_on" %in% columns)
  expect_false("resolved_at" %in% columns)
  expect_equal(migrated$status, "worn")
  expect_equal(as.character(migrated$worn_on), "2026-08-03")
  expect_equal(settings$weather_mode, "cold")
  expect_equal(
    settings$active_recommendation_id,
    "active-before-migration"
  )
  expect_equal(settings$state_version, 4)
  expect_equal(active$status, "active")
  expect_true(is.na(active$worn_on))
})

test_that("fresh schemas allow any nonnegative cooldown", {
  connection <- new_test_database()
  on.exit(db_disconnect(connection), add = TRUE)
  seed_test_catalog(connection)

  insert_cooldown <- function(recommendation_id, cooldown) {
    DBI::dbExecute(
      connection,
      paste(
        "INSERT INTO clothes_app.recommendations",
        "(recommendation_id, selection_cycle_id, outfit_id,",
        "catalog_publication_id, weather_mode, effective_cooldown, status,",
        "worn_on, top_item_name, top_img_url, bottom_item_name,",
        "bottom_img_url, shoes_item_name, shoes_img_url)",
        "VALUES (?, 'cycle-one', 'top_one--bottom_one--shoes_one',",
        "'publication-one', 'warm', ?, 'rerolled', NULL,",
        "'Top One', 'https://example.com/top.png',",
        "'Bottom One', 'https://example.com/bottom.png',",
        "'Shoes One', 'https://example.com/shoes.png')"
      ),
      params = list(recommendation_id, cooldown)
    )
  }

  expect_equal(insert_cooldown("cooldown-six", 6L), 1)
  expect_equal(insert_cooldown("cooldown-twelve", 12L), 1)
  expect_error(insert_cooldown("cooldown-negative", -1L), "CHECK constraint")
  expect_equal(
    database_contract_summary(connection)$cooldown_checks,
    "(effective_cooldown >= 0)"
  )
})

test_that("cooldown migration removes the old limit and preserves state", {
  connection <- new_legacy_cooldown_test_database()
  on.exit(db_disconnect(connection), add = TRUE)

  schema_path <- file.path(project_root, "db", "schema.sql")
  seed_test_catalog(connection)
  DBI::dbExecute(
    connection,
    paste(
      "INSERT INTO clothes_app.recommendations",
      "(recommendation_id, selection_cycle_id, outfit_id,",
      "catalog_publication_id, weather_mode, effective_cooldown, status,",
      "created_at, worn_on, top_item_name, top_img_url,",
      "bottom_item_name, bottom_img_url, shoes_item_name, shoes_img_url)",
      "VALUES",
      "('worn-before-migration', 'cycle-one',",
      "'top_one--bottom_one--shoes_one', 'publication-one', 'warm', 5,",
      "'worn', TIMESTAMPTZ '2026-08-03 15:00:00+00', DATE '2026-08-03',",
      "'Top One', 'https://example.com/top.png',",
      "'Bottom One', 'https://example.com/bottom.png',",
      "'Shoes One', 'https://example.com/shoes.png'),",
      "('active-before-migration', 'cycle-two',",
      "'top_one--bottom_one--shoes_one', 'publication-one', 'cold', 3,",
      "'active', TIMESTAMPTZ '2026-08-04 15:00:00+00', NULL,",
      "'Top One', 'https://example.com/top.png',",
      "'Bottom One', 'https://example.com/bottom.png',",
      "'Shoes One', 'https://example.com/shoes.png')"
    )
  )
  DBI::dbExecute(
    connection,
    paste(
      "UPDATE clothes_app.app_settings",
      "SET weather_mode = 'cold',",
      "active_recommendation_id = 'active-before-migration',",
      "state_version = 7"
    )
  )
  read_recommendations <- function() {
    DBI::dbGetQuery(
      connection,
      paste(
        "SELECT * FROM clothes_app.recommendations",
        "ORDER BY recommendation_id"
      )
    )
  }
  before <- read_recommendations()

  expect_true(migrate_recommendation_cooldown_limit(
    connection,
    read_schema_sql(schema_path)
  ))
  initialize_database_schema(connection, schema_path)
  expect_false(migrate_recommendation_cooldown_limit(
    connection,
    read_schema_sql(schema_path)
  ))

  settings <- DBI::dbGetQuery(
    connection,
    paste(
      "SELECT weather_mode, active_recommendation_id, state_version",
      "FROM clothes_app.app_settings"
    )
  )
  history <- DBI::dbGetQuery(
    connection,
    "SELECT recommendation_id, worn_on FROM clothes_app.wear_history"
  )

  expect_equal(read_recommendations(), before)
  expect_equal(settings$weather_mode, "cold")
  expect_equal(settings$active_recommendation_id, "active-before-migration")
  expect_equal(settings$state_version, 7)
  expect_equal(history$recommendation_id, "worn-before-migration")
  expect_equal(as.character(history$worn_on), "2026-08-03")
  expect_equal(
    database_contract_summary(connection)$cooldown_checks,
    "(effective_cooldown >= 0)"
  )
  expect_equal(
    DBI::dbExecute(
      connection,
      paste(
        "UPDATE clothes_app.recommendations",
        "SET effective_cooldown = 6",
        "WHERE recommendation_id = 'active-before-migration'"
      )
    ),
    1
  )
})

test_that("settings persist across a clean disconnect and reconnect", {
  database_directory <- tempfile("clothes-app-local-")
  database_path <- file.path(database_directory, "clothes_app_local.duckdb")
  local_config <- clothes_app_config
  local_config$local_database_path <- database_path
  on.exit(unlink(database_directory, recursive = TRUE), add = TRUE)

  first_connection <- db_connect_local_app(local_config)
  initialize_database_schema(
    first_connection,
    file.path(project_root, "db", "schema.sql")
  )
  DBI::dbExecute(
    first_connection,
    paste(
      "UPDATE clothes_app.app_settings",
      "SET weather_mode = 'cold', state_version = 1",
      "WHERE settings_id = 'singleton'"
    )
  )
  db_disconnect(first_connection)

  expect_true(file.exists(database_path))

  second_connection <- db_connect_local_app(local_config)
  on.exit(db_disconnect(second_connection), add = TRUE)
  contract <- database_contract_summary(second_connection)

  expect_equal(contract$settings$weather_mode, "cold")
  expect_equal(contract$settings$state_version, 1)
})
