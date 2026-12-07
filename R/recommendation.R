outfits_at_cooldown <- function(eligible_outfits, worn_top_ids, cooldown) {
  recent_top_ids <- utils::head(worn_top_ids, cooldown)

  eligible_outfits |>
    dplyr::filter(!.data$top_item_id %in% recent_top_ids)
}

resolve_effective_cooldown <- function(
  eligible_outfits,
  worn_top_ids,
  maximum_cooldown = clothes_app_config$recommendation_cooldown
) {
  if (nrow(eligible_outfits) == 0L) {
    stop(
      "No compatible, active outfits are eligible for this weather mode.",
      call. = FALSE
    )
  }

  for (cooldown in seq.int(maximum_cooldown, 0L)) {
    candidates <- outfits_at_cooldown(eligible_outfits, worn_top_ids, cooldown)

    if (nrow(candidates) > 0L) {
      return(as.integer(cooldown))
    }
  }
}

choose_random_value <- function(values, choose_index = sample.int) {
  values[[choose_index(length(values), 1L)]]
}

select_recommended_outfit <- function(
  eligible_outfits,
  worn_top_ids = character(),
  shown_outfit_ids = character(),
  effective_cooldown = NULL,
  choose_index = sample.int,
  maximum_cooldown = clothes_app_config$recommendation_cooldown
) {
  if (is.null(effective_cooldown)) {
    effective_cooldown <- resolve_effective_cooldown(
      eligible_outfits,
      worn_top_ids,
      maximum_cooldown
    )
  }

  cooldown_candidates <- outfits_at_cooldown(
    eligible_outfits,
    worn_top_ids,
    effective_cooldown
  )

  if (nrow(cooldown_candidates) == 0L) {
    stop(
      "No outfit is available at the selection cycle's fixed cooldown.",
      call. = FALSE
    )
  }

  # Prefer combinations not yet shown in this cycle; once all have been
  # shown, the full set becomes available again.
  unseen_candidates <- cooldown_candidates |>
    dplyr::filter(!.data$outfit_id %in% shown_outfit_ids)
  selection_pool <- if (nrow(unseen_candidates) > 0L) {
    unseen_candidates
  } else {
    cooldown_candidates
  }

  # Choose the top first so tops with more combinations are not favored.
  selected_top_id <- choose_random_value(
    unique(selection_pool$top_item_id),
    choose_index
  )
  top_outfits <- selection_pool |>
    dplyr::filter(.data$top_item_id == selected_top_id)
  selected_outfit_id <- choose_random_value(top_outfits$outfit_id, choose_index)

  list(
    outfit = top_outfits |>
      dplyr::filter(.data$outfit_id == selected_outfit_id),
    effective_cooldown = as.integer(effective_cooldown)
  )
}
