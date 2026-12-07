read_catalog_sheet <- function(config = clothes_app_config) {
  googlesheets4::gs4_auth(email = TRUE, scopes = "spreadsheets.readonly")

  googlesheets4::read_sheet(
    ss = config$spreadsheet_id,
    sheet = config$spreadsheet_tab,
    col_types = "c",
    .name_repair = "minimal"
  ) |>
    tibble::as_tibble()
}

read_published_catalog <- function(
  connection,
  config = clothes_app_config
) {
  DBI::dbGetQuery(
    connection,
    sprintf(
      paste(
        "SELECT item_id, item_name, category, color, season, img_url, active",
        "FROM %s ORDER BY item_id"
      ),
      db_table_name(connection, "clothing_items", config)
    )
  ) |>
    tibble::as_tibble()
}

read_published_outfits <- function(
  connection,
  config = clothes_app_config
) {
  DBI::dbGetQuery(
    connection,
    sprintf(
      paste(
        "SELECT outfit_id, top_item_id, bottom_item_id, shoes_item_id,",
        "is_compatible, exclusion_reason",
        "FROM %s ORDER BY outfit_id"
      ),
      db_table_name(connection, "outfits", config)
    )
  ) |>
    tibble::as_tibble()
}

compare_catalog_rows <- function(incoming, existing, id_column) {
  columns <- setdiff(names(incoming), id_column)
  joined <- dplyr::inner_join(
    incoming,
    existing,
    by = id_column,
    suffix = c("_incoming", "_existing")
  )
  changed <- purrr::map(columns, function(column) {
    incoming_values <- joined[[paste0(column, "_incoming")]]
    existing_values <- joined[[paste0(column, "_existing")]]
    !dplyr::coalesce(
      incoming_values == existing_values,
      is.na(incoming_values) & is.na(existing_values)
    )
  }) |>
    purrr::reduce(`|`, .init = rep(FALSE, nrow(joined)))

  list(
    new_ids = dplyr::anti_join(incoming, existing, by = id_column)[[id_column]],
    missing_ids = dplyr::anti_join(existing, incoming, by = id_column)[[id_column]],
    updated_ids = joined[[id_column]][changed],
    unchanged_ids = joined[[id_column]][!changed],
    joined = joined
  )
}

count_rows <- function(connection, table, config = clothes_app_config) {
  DBI::dbGetQuery(
    connection,
    sprintf(
      "SELECT count(*) AS n FROM %s",
      db_table_name(connection, table, config)
    )
  )$n
}

build_catalog_publish_plan <- function(
  connection,
  catalog,
  outfits,
  config = clothes_app_config
) {
  existing_catalog <- read_published_catalog(connection, config)
  existing_outfits <- read_published_outfits(connection, config)
  items <- compare_catalog_rows(catalog, existing_catalog, "item_id")
  combinations <- compare_catalog_rows(outfits, existing_outfits, "outfit_id")

  category_changes <- items$joined |>
    dplyr::filter(category_incoming != category_existing)

  issues <- dplyr::bind_rows(
    no_catalog_issues(),
    purrr::map_dfr(
      items$missing_ids,
      ~ new_catalog_issue(
        "error",
        NA_integer_,
        "item_id",
        .x,
        "Previously published item is missing; restore it with active = FALSE."
      )
    ),
    new_catalog_issue(
      rep("error", nrow(category_changes)),
      NA_integer_,
      "category",
      category_changes$item_id,
      paste0(
        "Published category cannot change from ",
        category_changes$category_existing,
        " to ",
        category_changes$category_incoming,
        "."
      )
    ),
    purrr::map_dfr(
      combinations$missing_ids,
      ~ new_catalog_issue(
        "error",
        NA_integer_,
        "outfit_id",
        .x,
        "Previously generated outfit is absent from the current combination set."
      )
    )
  )

  list(
    summary = tibble::tibble(
      entity = c("clothing_items", "outfits"),
      existing = c(nrow(existing_catalog), nrow(existing_outfits)),
      incoming = c(nrow(catalog), nrow(outfits)),
      new = lengths(list(items$new_ids, combinations$new_ids)),
      updated = lengths(list(items$updated_ids, combinations$updated_ids)),
      unchanged = lengths(list(items$unchanged_ids, combinations$unchanged_ids))
    ),
    protected_counts = tibble::tibble(
      protected_object = c("app_settings", "recommendations"),
      rows = c(
        count_rows(connection, "app_settings", config),
        count_rows(connection, "recommendations", config)
      )
    ),
    issues = issues
  )
}

# Upserts the staged rows into one production table. Existing rows are
# updated in place and new rows are inserted; nothing is deleted.
upsert_from_staging <- function(
  connection,
  table,
  staging_table,
  id_column,
  update_columns,
  config = clothes_app_config
) {
  target <- db_table_name(connection, table, config)

  DBI::dbExecute(
    connection,
    sprintf(
      "UPDATE %s AS target SET %s FROM %s AS stage WHERE target.%s = stage.%s",
      target,
      paste0(update_columns, " = stage.", update_columns, collapse = ", "),
      staging_table,
      id_column,
      id_column
    )
  )
  DBI::dbExecute(
    connection,
    sprintf(
      paste(
        "INSERT INTO %s SELECT stage.* FROM %s AS stage",
        "LEFT JOIN %s AS existing USING (%s)",
        "WHERE existing.%s IS NULL"
      ),
      target,
      staging_table,
      target,
      id_column,
      id_column
    )
  )
}

stage_rows <- function(connection, table, staging_table, rows, config) {
  DBI::dbExecute(
    connection,
    sprintf(
      "CREATE OR REPLACE TEMP TABLE %s AS SELECT * FROM %s WHERE FALSE",
      staging_table,
      db_table_name(connection, table, config)
    )
  )
  DBI::dbAppendTable(connection, staging_table, rows)
}

publish_catalog_transaction <- function(
  connection,
  catalog,
  outfits,
  publication_id = db_new_uuid(connection),
  config = clothes_app_config
) {
  receipt <- DBI::dbWithTransaction(connection, {
    plan <- build_catalog_publish_plan(connection, catalog, outfits, config)

    if (catalog_has_errors(plan)) {
      stop("Catalog publication failed its existing-catalog checks.", call. = FALSE)
    }

    published_at <- DBI::dbGetQuery(
      connection,
      "SELECT current_timestamp AS published_at"
    )$published_at[[1]]
    publication <- list(
      catalog_publication_id = publication_id,
      published_at = published_at
    )

    stage_rows(
      connection,
      "clothing_items",
      "catalog_items_staging",
      dplyr::mutate(catalog, !!!publication),
      config
    )
    stage_rows(
      connection,
      "outfits",
      "catalog_outfits_staging",
      dplyr::mutate(outfits, !!!publication),
      config
    )

    upsert_from_staging(
      connection,
      "clothing_items",
      "catalog_items_staging",
      "item_id",
      c(
        "item_name", "category", "color", "season", "img_url", "active",
        "catalog_publication_id", "published_at"
      ),
      config
    )
    upsert_from_staging(
      connection,
      "outfits",
      "catalog_outfits_staging",
      "outfit_id",
      c(
        "is_compatible", "exclusion_reason",
        "catalog_publication_id", "published_at"
      ),
      config
    )

    DBI::dbExecute(connection, "DROP TABLE catalog_outfits_staging")
    DBI::dbExecute(connection, "DROP TABLE catalog_items_staging")

    list(
      publication_id = publication_id,
      published_at = published_at,
      summary = plan$summary
    )
  })

  invisible(receipt)
}
