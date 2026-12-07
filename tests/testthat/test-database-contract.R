test_that("schema creates the designed objects and warm singleton", {
  connection <- new_test_database()
  on.exit(db_disconnect(connection), add = TRUE)

  contract <- database_contract_summary(connection)

  expect_setequal(
    contract$objects$table_name,
    c("app_settings", "clothing_items", "outfits", "recommendations", "wear_history")
  )
  expect_equal(contract$settings$settings_id, "singleton")
  expect_equal(contract$settings$weather_mode, "warm")
  expect_true(is.na(contract$settings$active_recommendation_id))
  expect_equal(contract$settings$state_version, 0)
})

test_that("reinitialization preserves settings and recommendation history", {
  connection <- new_test_database()
  on.exit(db_disconnect(connection), add = TRUE)
  seed_test_catalog(connection)
  chosen <- choose_active_recommendation(connection, 0L, choose_index = choose_first_index)
  change_weather_mode(connection, "cold", 1L, active_id(chosen))

  initialize_database_schema(connection, file.path(project_root, "db", "schema.sql"))

  settings <- database_contract_summary(connection)$settings
  expect_equal(settings$weather_mode, "cold")
  expect_equal(settings$state_version, 2)
  expect_equal(count_table_rows(connection, "recommendations"), 1)
  expect_equal(count_table_rows(connection, "clothing_items"), 3)
})
