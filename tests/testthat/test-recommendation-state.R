test_that("choosing saves one active recommendation with its display snapshot", {
  connection <- new_test_database()
  on.exit(db_disconnect(connection), add = TRUE)
  seed_test_catalog(connection)

  result <- choose_active_recommendation(connection, 0L, choose_index = choose_first_index)
  recommendation <- result$state$recommendation

  expect_true(result$changed)
  expect_false(result$stale)
  expect_equal(recommendation$status, "active")
  expect_equal(
    c(recommendation$top_item_name, recommendation$bottom_item_name, recommendation$shoes_item_name),
    c("top_one", "bottom_one", "shoes_one")
  )
  expect_equal(recommendation$effective_cooldown, 6L)
  expect_equal(result$state$settings$state_version, 1)
  expect_equal(active_id(result), recommendation$recommendation_id)
})

test_that("the active recommendation survives reconnecting", {
  database_path <- tempfile(fileext = ".duckdb")
  on.exit(unlink(database_path), add = TRUE)
  first_connection <- new_test_database(database_path)
  seed_test_catalog(first_connection)
  created <- choose_active_recommendation(first_connection, 0L, choose_index = choose_first_index)
  db_disconnect(first_connection)

  second_connection <- db_connect_local(database_path)
  on.exit(db_disconnect(second_connection), add = TRUE)

  expect_equal(
    read_recommendation_state(second_connection)$recommendation$recommendation_id,
    active_id(created)
  )
})

test_that("a failed transition rolls back cleanly", {
  connection <- new_test_database()
  on.exit(db_disconnect(connection), add = TRUE)
  seed_test_catalog(connection)
  DBI::dbExecute(connection, "UPDATE clothes_app.clothing_items SET active = FALSE")

  expect_error(
    choose_active_recommendation(connection, 0L, choose_index = choose_first_index),
    "No compatible, active outfits"
  )

  state <- read_recommendation_state(connection)
  expect_true(is.na(state$settings$active_recommendation_id))
  expect_equal(state$settings$state_version, 0)
  expect_equal(count_table_rows(connection, "recommendations"), 0)
})

test_that("rerolling replaces the active row within the same cycle", {
  connection <- new_test_database()
  on.exit(db_disconnect(connection), add = TRUE)
  seed_test_catalog(connection, compatibility_catalog_fixture())
  first <- choose_active_recommendation(connection, 0L, choose_index = choose_first_index)

  rerolled <- reroll_active_recommendation(
    connection, 1L, active_id(first),
    choose_index = choose_first_index
  )
  rows <- DBI::dbGetQuery(
    connection,
    "SELECT selection_cycle_id, outfit_id, effective_cooldown, status FROM clothes_app.recommendations"
  )

  expect_true(rerolled$changed)
  expect_false(rerolled$state$recommendation$outfit_id == first$state$recommendation$outfit_id)
  expect_setequal(rows$status, c("active", "rerolled"))
  expect_equal(dplyr::n_distinct(rows$selection_cycle_id), 1L)
  expect_equal(unique(rows$effective_cooldown), 6L)
  expect_length(read_recent_worn_top_ids(connection), 0L)
})

test_that("stale or repeated actions reload state without writing", {
  connection <- new_test_database()
  on.exit(db_disconnect(connection), add = TRUE)
  seed_test_catalog(connection, compatibility_catalog_fixture())

  chosen <- choose_active_recommendation(connection, 0L, choose_index = choose_first_index)
  repeated_choose <- choose_active_recommendation(connection, 0L, choose_index = choose_first_index)
  revealed <- choose_active_recommendation(connection, 1L, active_id(chosen))

  expect_true(repeated_choose$stale)
  expect_false(revealed$stale)
  expect_false(revealed$changed)
  expect_equal(active_id(revealed), active_id(chosen))

  rerolled <- reroll_active_recommendation(connection, 1L, active_id(chosen))
  repeated_reroll <- reroll_active_recommendation(connection, 1L, active_id(chosen))

  expect_true(repeated_reroll$stale)
  expect_equal(active_id(repeated_reroll), active_id(rerolled))

  today <- current_display_date()
  confirm_worn_recommendation(connection, 2L, active_id(rerolled), today)
  repeated_confirm <- confirm_worn_recommendation(connection, 2L, active_id(rerolled), today)

  expect_true(repeated_confirm$stale)

  change_weather_mode(connection, "cold", 3L)
  repeated_weather <- change_weather_mode(connection, "cold", 3L)

  expect_true(repeated_weather$stale)
  expect_equal(repeated_weather$state$settings$state_version, 4)
  expect_equal(count_table_rows(connection, "recommendations"), 2)
})

test_that("wear dates must be valid dates that are not in the future", {
  today <- as.Date("2026-10-04")

  expect_equal(validate_worn_on(today - 3L, today), today - 3L)
  expect_error(validate_worn_on("2026-10-04", today), "valid Date")
  expect_error(validate_worn_on(as.Date(NA), today), "valid Date")
  expect_error(validate_worn_on(today + 1L, today), "future")
})

test_that("confirming records the wear date and history lists it newest first", {
  connection <- new_test_database()
  on.exit(db_disconnect(connection), add = TRUE)
  seed_test_catalog(connection)
  wear <- function(version, worn_on) {
    chosen <- choose_active_recommendation(connection, version, choose_index = choose_first_index)
    confirm_worn_recommendation(connection, version + 1L, active_id(chosen), worn_on)
  }

  first <- wear(0L, as.Date("2026-08-02"))
  wear(2L, as.Date("2026-08-01"))
  history <- read_wear_history(connection)

  expect_true(first$changed)
  expect_true(is.na(active_id(first)))
  expect_equal(nrow(first$state$recommendation), 0L)
  expect_equal(as.character(history$worn_on), c("2026-08-02", "2026-08-01"))
  expect_equal(history$top_item_name, c("top_one", "top_one"))
})

test_that("only worn tops count toward the cooldown", {
  connection <- new_test_database()
  on.exit(db_disconnect(connection), add = TRUE)
  seed_test_catalog(connection, compatibility_catalog_fixture())
  top_of <- function(result) {
    sub("--.*", "", result$state$recommendation$outfit_id)
  }

  first <- choose_active_recommendation(connection, 0L, choose_index = choose_first_index)
  confirm_worn_recommendation(connection, 1L, active_id(first), current_display_date())
  second <- choose_active_recommendation(connection, 2L, choose_index = choose_first_index)

  expect_equal(read_recent_worn_top_ids(connection), top_of(first))
  expect_false(top_of(second) == top_of(first))
})

test_that("changing weather invalidates the active outfit and persists", {
  connection <- new_test_database()
  on.exit(db_disconnect(connection), add = TRUE)
  seed_test_catalog(
    connection,
    test_items(
      c("top_warm", "top_cold", "bottom_all", "shoes_all"),
      c("top", "top", "bottom", "shoes"),
      c("white", "blue", "black", "white"),
      season = c("warm", "cold", "all", "all")
    )
  )
  warm <- choose_active_recommendation(connection, 0L, choose_index = choose_first_index)

  unchanged <- change_weather_mode(connection, "warm", 1L, active_id(warm))
  changed <- change_weather_mode(connection, "cold", 1L, active_id(warm))
  cold <- choose_active_recommendation(connection, 2L, choose_index = choose_first_index)
  invalidated_status <- DBI::dbGetQuery(
    connection,
    "SELECT status FROM clothes_app.recommendations WHERE recommendation_id = ?",
    params = list(active_id(warm))
  )$status

  expect_false(unchanged$changed)
  expect_false(unchanged$stale)
  expect_true(changed$changed)
  expect_true(is.na(active_id(changed)))
  expect_equal(changed$state$settings$weather_mode, "cold")
  expect_equal(invalidated_status, "season_invalidated")
  expect_equal(warm$state$recommendation$top_item_name, "top_warm")
  expect_equal(cold$state$recommendation$top_item_name, "top_cold")
})
