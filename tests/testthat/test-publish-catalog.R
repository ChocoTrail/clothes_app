uuid_pattern <- "^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$"

test_that("the plan counts new, updated, and unchanged rows", {
  connection <- new_test_database()
  on.exit(db_disconnect(connection), add = TRUE)
  catalog <- compatibility_catalog_fixture()
  outfits <- generate_outfits(catalog)

  first_plan <- build_catalog_publish_plan(connection, catalog, outfits)
  publish_catalog_transaction(connection, catalog, outfits)
  catalog$item_name[catalog$item_id == "top_black"] <- "Renamed Top"
  second_plan <- build_catalog_publish_plan(connection, catalog, outfits)

  expect_false(catalog_has_errors(first_plan))
  expect_equal(first_plan$summary$new, c(6, 8))
  expect_equal(first_plan$protected_counts$rows, c(1, 0))
  expect_false(catalog_has_errors(second_plan))
  expect_equal(second_plan$summary$new, c(0, 0))
  expect_equal(second_plan$summary$updated, c(1, 0))
  expect_equal(second_plan$summary$unchanged, c(5, 8))
})

test_that("the plan rejects removed items and category changes", {
  connection <- new_test_database()
  on.exit(db_disconnect(connection), add = TRUE)
  seed_test_catalog(connection, compatibility_catalog_fixture())
  catalog <- compatibility_catalog_fixture() |>
    dplyr::filter(item_id != "shoes_gray")
  catalog$category[catalog$item_id == "top_white"] <- "bottom"

  plan <- build_catalog_publish_plan(connection, catalog, generate_outfits(catalog))
  issue_for <- function(value) plan$issues$message[plan$issues$value == value]

  expect_true(catalog_has_errors(plan))
  expect_match(issue_for("shoes_gray"), "restore it")
  expect_match(issue_for("top_white"), "cannot change from top to bottom")
})

test_that("a preview does not write", {
  connection <- new_test_database()
  on.exit(db_disconnect(connection), add = TRUE)

  suppressMessages(capture.output(
    preview <- publish_catalog(
      raw_catalog = compatibility_catalog_fixture(),
      connection = connection
    )
  ))

  expect_null(preview$receipt)
  expect_equal(count_table_rows(connection, "clothing_items"), 0)
  expect_equal(count_table_rows(connection, "outfits"), 0)
})

test_that("a write publishes every row under one publication ID", {
  connection <- new_test_database()
  on.exit(db_disconnect(connection), add = TRUE)

  suppressMessages(capture.output(
    result <- publish_catalog(
      write = TRUE,
      raw_catalog = compatibility_catalog_fixture(),
      connection = connection
    )
  ))
  publication_ids <- DBI::dbGetQuery(
    connection,
    paste(
      "SELECT catalog_publication_id FROM clothes_app.clothing_items",
      "UNION SELECT catalog_publication_id FROM clothes_app.outfits"
    )
  )$catalog_publication_id

  expect_match(result$receipt$publication_id, uuid_pattern)
  expect_equal(publication_ids, result$receipt$publication_id)
  expect_equal(count_table_rows(connection, "clothing_items"), 6)
  expect_equal(count_table_rows(connection, "outfits"), 8)
})

test_that("publication leaves settings and recommendations untouched", {
  connection <- new_test_database()
  on.exit(db_disconnect(connection), add = TRUE)
  seed_test_catalog(connection)
  choose_active_recommendation(connection, 0L, choose_index = choose_first_index)
  read_protected <- function() {
    list(
      DBI::dbGetQuery(connection, "SELECT * FROM clothes_app.app_settings"),
      DBI::dbGetQuery(connection, "SELECT * FROM clothes_app.recommendations")
    )
  }
  before <- read_protected()
  catalog <- single_outfit_catalog()
  catalog$item_name[1] <- "Renamed Top"

  publish_catalog_transaction(connection, catalog, generate_outfits(catalog))

  expect_identical(read_protected(), before)
  expect_equal(
    DBI::dbGetQuery(
      connection,
      "SELECT item_name FROM clothes_app.clothing_items WHERE item_id = 'top_one'"
    )$item_name,
    "Renamed Top"
  )
})

test_that("a failed write rolls back both catalog tables", {
  connection <- new_test_database()
  on.exit(db_disconnect(connection), add = TRUE)
  catalog <- compatibility_catalog_fixture()
  invalid_outfits <- generate_outfits(catalog)
  invalid_outfits$shoes_item_id[1] <- "missing_shoes"

  expect_error(
    publish_catalog_transaction(connection, catalog, invalid_outfits),
    "foreign key|constraint",
    ignore.case = TRUE
  )
  expect_equal(count_table_rows(connection, "clothing_items"), 0)
  expect_equal(count_table_rows(connection, "outfits"), 0)
})
