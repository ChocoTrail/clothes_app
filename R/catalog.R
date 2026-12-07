validate_weather_mode <- function(
  weather_mode,
  config = clothes_app_config
) {
  if (
    length(weather_mode) != 1L
    || is.na(weather_mode)
    || !weather_mode %in% config$weather_modes
  ) {
    stop("Weather mode must be warm or cold.", call. = FALSE)
  }

  invisible(weather_mode)
}

read_eligible_catalog_outfits <- function(
  connection,
  weather_mode,
  config = clothes_app_config
) {
  read_table <- function(columns, table) {
    DBI::dbGetQuery(
      connection,
      sprintf(
        "SELECT %s FROM %s ORDER BY 1",
        columns,
        db_table_name(connection, table, config)
      )
    ) |>
      tibble::as_tibble()
  }

  eligible_catalog_outfits(
    read_table(
      "item_id, item_name, category, season, img_url, active",
      "clothing_items"
    ),
    read_table(
      paste(
        "outfit_id, top_item_id, bottom_item_id, shoes_item_id,",
        "is_compatible, catalog_publication_id"
      ),
      "outfits"
    ),
    weather_mode,
    config
  )
}

catalog_items_for_role <- function(catalog, role) {
  catalog |>
    dplyr::filter(.data$category == role) |>
    dplyr::transmute(
      "{role}_item_id" := .data$item_id,
      "{role}_item_name" := .data$item_name,
      "{role}_img_url" := .data$img_url,
      "{role}_season" := .data$season,
      "{role}_active" := .data$active
    )
}

eligible_catalog_outfits <- function(
  catalog,
  outfits,
  weather_mode,
  config = clothes_app_config
) {
  validate_weather_mode(weather_mode, config)

  outfits |>
    dplyr::filter(.data$is_compatible) |>
    dplyr::inner_join(catalog_items_for_role(catalog, "top"), by = "top_item_id") |>
    dplyr::inner_join(
      catalog_items_for_role(catalog, "bottom"),
      by = "bottom_item_id"
    ) |>
    dplyr::inner_join(
      catalog_items_for_role(catalog, "shoes"),
      by = "shoes_item_id"
    ) |>
    dplyr::filter(
      .data$top_active,
      .data$bottom_active,
      .data$shoes_active,
      .data$top_season %in% c("all", weather_mode),
      .data$bottom_season %in% c("all", weather_mode),
      .data$shoes_season %in% c("all", weather_mode)
    ) |>
    dplyr::select(
      -dplyr::ends_with("_active"),
      -dplyr::ends_with("_season")
    )
}
