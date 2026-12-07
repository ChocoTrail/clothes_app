project_root <- normalizePath(testthat::test_path("..", ".."), mustWork = TRUE)

local({
  prior_directory <- setwd(project_root)
  on.exit(setwd(prior_directory))

  # Also sources R/config.R, R/database.R, and scripts/lib/.
  source(file.path("scripts", "publish_catalog.R"))
  source(file.path("R", "catalog.R"))
  source(file.path("R", "recommendation.R"))
  source(file.path("R", "recommendation_state.R"))
})

new_test_database <- function(path = ":memory:") {
  connection <- db_connect_local(path)
  initialize_database_schema(
    connection,
    file.path(project_root, "db", "schema.sql")
  )
  connection
}

choose_first_index <- function(n, size) 1L

test_items <- function(item_id, category, color, season = "all", active = TRUE) {
  tibble::tibble(
    item_id = item_id,
    item_name = item_id,
    category = category,
    color = color,
    season = season,
    img_url = paste0("https://example.com/", item_id, ".png"),
    active = active
  )
}

compatibility_catalog_fixture <- function() {
  test_items(
    c("top_black", "top_white", "bottom_darkblue", "bottom_khaki", "shoes_gray", "shoes_black"),
    c("top", "top", "bottom", "bottom", "shoes", "shoes"),
    c("black", "white", "darkblue", "khaki", "gray", "black")
  )
}

single_outfit_catalog <- function() {
  test_items(
    c("top_one", "bottom_one", "shoes_one"),
    c("top", "bottom", "shoes"),
    c("black", "gray", "black")
  )
}

seed_test_catalog <- function(connection, catalog = single_outfit_catalog()) {
  publish_catalog_transaction(connection, catalog, generate_outfits(catalog))
}

count_table_rows <- function(connection, table) {
  DBI::dbGetQuery(
    connection,
    paste0("SELECT count(*) AS n FROM clothes_app.", table)
  )$n
}

active_id <- function(result) {
  result$state$settings$active_recommendation_id[[1]]
}
