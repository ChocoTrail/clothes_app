read_recommendation_state <- function(
  connection,
  config = clothes_app_config
) {
  settings <- DBI::dbGetQuery(
    connection,
    sprintf(
      paste(
        "SELECT settings_id, weather_mode, active_recommendation_id,",
        "state_version, updated_at",
        "FROM %s WHERE settings_id = ?"
      ),
      db_table_name(connection, "app_settings", config)
    ),
    params = list(config$settings_id)
  ) |>
    tibble::as_tibble()

  if (nrow(settings) != 1L) {
    stop("The singleton application settings row is missing.", call. = FALSE)
  }

  recommendation <- DBI::dbGetQuery(
    connection,
    sprintf(
      "SELECT * FROM %s WHERE recommendation_id = ?",
      db_table_name(connection, "recommendations", config)
    ),
    params = list(settings$active_recommendation_id[[1]])
  ) |>
    tibble::as_tibble()

  list(settings = settings, recommendation = recommendation)
}

read_recent_worn_top_ids <- function(
  connection,
  config = clothes_app_config
) {
  DBI::dbGetQuery(
    connection,
    sprintf(
      paste(
        "SELECT outfits.top_item_id",
        "FROM %s AS recommendations",
        "JOIN %s AS outfits USING (outfit_id)",
        "WHERE recommendations.status = 'worn'",
        "ORDER BY recommendations.worn_on DESC,",
        "recommendations.recommendation_id DESC",
        "LIMIT ?"
      ),
      db_table_name(connection, "recommendations", config),
      db_table_name(connection, "outfits", config)
    ),
    params = list(config$recommendation_cooldown)
  )$top_item_id
}

read_wear_history <- function(
  connection,
  config = clothes_app_config
) {
  DBI::dbGetQuery(
    connection,
    sprintf(
      paste(
        "SELECT recommendation_id, weather_mode, worn_on,",
        "top_item_name, top_img_url, bottom_item_name, bottom_img_url,",
        "shoes_item_name, shoes_img_url",
        "FROM %s",
        "ORDER BY worn_on DESC, recommendation_id DESC"
      ),
      db_table_name(connection, "wear_history", config)
    )
  ) |>
    tibble::as_tibble()
}

read_cycle_shown_outfit_ids <- function(
  connection,
  selection_cycle_id,
  config = clothes_app_config
) {
  DBI::dbGetQuery(
    connection,
    sprintf(
      "SELECT outfit_id FROM %s WHERE selection_cycle_id = ?",
      db_table_name(connection, "recommendations", config)
    ),
    params = list(selection_cycle_id)
  )$outfit_id
}

current_display_date <- function(
  now = Sys.time(),
  config = clothes_app_config
) {
  as.Date(now, tz = config$display_timezone)
}

validate_worn_on <- function(worn_on, today = current_display_date()) {
  if (length(worn_on) != 1L || !inherits(worn_on, "Date") || is.na(worn_on)) {
    stop("Wear date must be one valid Date.", call. = FALSE)
  }

  if (worn_on > today) {
    stop("Wear date cannot be in the future.", call. = FALSE)
  }

  worn_on
}

# Runs one state transition in a transaction. The caller supplies the state
# version and active recommendation it last saw; if either has changed, the
# transition is skipped and the current state is returned as stale. Otherwise
# `apply_change(state)` performs the writes and returns whether it changed
# anything.
transition_recommendation_state <- function(
  connection,
  starting_state_version,
  starting_active_recommendation_id,
  apply_change,
  config = clothes_app_config
) {
  starting_active_recommendation_id <- as.character(
    starting_active_recommendation_id %||% NA_character_
  )

  result <- DBI::dbWithTransaction(connection, {
    state <- read_recommendation_state(connection, config)
    stale <- !(
      state$settings$state_version[[1]] == starting_state_version
      && identical(
        as.character(state$settings$active_recommendation_id[[1]]),
        starting_active_recommendation_id
      )
    )
    changed <- !stale && apply_change(state)

    list(
      state = if (changed) read_recommendation_state(connection, config) else state,
      changed = changed,
      stale = stale
    )
  })

  invisible(result)
}

update_app_settings <- function(
  connection,
  state,
  assignments,
  parameters = list(),
  config = clothes_app_config
) {
  updated <- DBI::dbExecute(
    connection,
    sprintf(
      paste(
        "UPDATE %s",
        "SET %s, state_version = state_version + 1,",
        "updated_at = current_timestamp",
        "WHERE settings_id = ? AND state_version = ?",
        "AND active_recommendation_id IS NOT DISTINCT FROM ?"
      ),
      db_table_name(connection, "app_settings", config),
      assignments
    ),
    params = c(
      parameters,
      list(
        config$settings_id,
        state$settings$state_version[[1]],
        state$settings$active_recommendation_id[[1]]
      )
    )
  )

  if (updated != 1L) {
    stop("Application state changed during the update.", call. = FALSE)
  }
}

resolve_active_recommendation <- function(
  connection,
  recommendation_id,
  status,
  worn_on = as.Date(NA),
  config = clothes_app_config
) {
  updated <- DBI::dbExecute(
    connection,
    sprintf(
      paste(
        "UPDATE %s SET status = ?, worn_on = ?",
        "WHERE recommendation_id = ? AND status = 'active'"
      ),
      db_table_name(connection, "recommendations", config)
    ),
    params = list(status, worn_on, recommendation_id)
  )

  if (updated != 1L) {
    stop("The active recommendation changed during the update.", call. = FALSE)
  }
}

insert_active_recommendation <- function(
  connection,
  selection,
  selection_cycle_id,
  weather_mode,
  config = clothes_app_config
) {
  outfit <- selection$outfit
  recommendation_id <- db_new_uuid(connection)

  DBI::dbExecute(
    connection,
    sprintf(
      paste(
        "INSERT INTO %s",
        "(recommendation_id, selection_cycle_id, outfit_id,",
        "catalog_publication_id, weather_mode, effective_cooldown, status,",
        "top_item_name, top_img_url, bottom_item_name, bottom_img_url,",
        "shoes_item_name, shoes_img_url)",
        "VALUES (?, ?, ?, ?, ?, ?, 'active', ?, ?, ?, ?, ?, ?)"
      ),
      db_table_name(connection, "recommendations", config)
    ),
    params = list(
      recommendation_id,
      selection_cycle_id,
      outfit$outfit_id[[1]],
      outfit$catalog_publication_id[[1]],
      weather_mode,
      selection$effective_cooldown,
      outfit$top_item_name[[1]],
      outfit$top_img_url[[1]],
      outfit$bottom_item_name[[1]],
      outfit$bottom_img_url[[1]],
      outfit$shoes_item_name[[1]],
      outfit$shoes_img_url[[1]]
    )
  )

  recommendation_id
}

choose_active_recommendation <- function(
  connection,
  starting_state_version,
  starting_active_recommendation_id = NULL,
  choose_index = sample.int,
  config = clothes_app_config
) {
  transition_recommendation_state(
    connection,
    starting_state_version,
    starting_active_recommendation_id,
    function(state) {
      # An existing active recommendation is revealed rather than replaced.
      if (nrow(state$recommendation) > 0L) {
        return(FALSE)
      }

      weather_mode <- state$settings$weather_mode[[1]]
      selection <- select_recommended_outfit(
        read_eligible_catalog_outfits(connection, weather_mode, config),
        worn_top_ids = read_recent_worn_top_ids(connection, config),
        choose_index = choose_index,
        maximum_cooldown = config$recommendation_cooldown
      )
      recommendation_id <- insert_active_recommendation(
        connection,
        selection,
        db_new_uuid(connection),
        weather_mode,
        config
      )
      update_app_settings(
        connection,
        state,
        "active_recommendation_id = ?",
        list(recommendation_id),
        config
      )
      TRUE
    },
    config
  )
}

reroll_active_recommendation <- function(
  connection,
  starting_state_version,
  starting_active_recommendation_id,
  choose_index = sample.int,
  config = clothes_app_config
) {
  transition_recommendation_state(
    connection,
    starting_state_version,
    starting_active_recommendation_id,
    function(state) {
      current <- state$recommendation
      if (nrow(current) == 0L) {
        stop("There is no active recommendation to reroll.", call. = FALSE)
      }

      weather_mode <- state$settings$weather_mode[[1]]
      cycle_id <- current$selection_cycle_id[[1]]
      selection <- select_recommended_outfit(
        read_eligible_catalog_outfits(connection, weather_mode, config),
        worn_top_ids = read_recent_worn_top_ids(connection, config),
        shown_outfit_ids = read_cycle_shown_outfit_ids(
          connection,
          cycle_id,
          config
        ),
        effective_cooldown = current$effective_cooldown[[1]],
        choose_index = choose_index
      )
      replacement_id <- insert_active_recommendation(
        connection,
        selection,
        cycle_id,
        weather_mode,
        config
      )
      update_app_settings(
        connection,
        state,
        "active_recommendation_id = ?",
        list(replacement_id),
        config
      )
      resolve_active_recommendation(
        connection,
        current$recommendation_id[[1]],
        "rerolled",
        config = config
      )
      TRUE
    },
    config
  )
}

confirm_worn_recommendation <- function(
  connection,
  starting_state_version,
  starting_active_recommendation_id,
  worn_on,
  config = clothes_app_config
) {
  worn_on <- validate_worn_on(worn_on, current_display_date(config = config))

  transition_recommendation_state(
    connection,
    starting_state_version,
    starting_active_recommendation_id,
    function(state) {
      if (nrow(state$recommendation) == 0L) {
        stop("There is no active recommendation to confirm.", call. = FALSE)
      }

      update_app_settings(
        connection,
        state,
        "active_recommendation_id = NULL",
        config = config
      )
      resolve_active_recommendation(
        connection,
        state$recommendation$recommendation_id[[1]],
        "worn",
        worn_on,
        config
      )
      TRUE
    },
    config
  )
}

change_weather_mode <- function(
  connection,
  weather_mode,
  starting_state_version,
  starting_active_recommendation_id = NULL,
  config = clothes_app_config
) {
  validate_weather_mode(weather_mode, config)

  transition_recommendation_state(
    connection,
    starting_state_version,
    starting_active_recommendation_id,
    function(state) {
      if (identical(state$settings$weather_mode[[1]], weather_mode)) {
        return(FALSE)
      }

      update_app_settings(
        connection,
        state,
        "weather_mode = ?, active_recommendation_id = NULL",
        list(weather_mode),
        config
      )

      if (nrow(state$recommendation) > 0L) {
        resolve_active_recommendation(
          connection,
          state$recommendation$recommendation_id[[1]],
          "season_invalidated",
          config = config
        )
      }

      TRUE
    },
    config
  )
}
