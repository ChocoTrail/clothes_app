test_that("eligibility applies compatibility, active, and weather rules", {
  catalog <- test_items(
    c("top_all", "top_cold", "top_inactive", "bottom_all", "shoes_warm", "shoes_cold"),
    c("top", "top", "top", "bottom", "shoes", "shoes"),
    c("white", "blue", "blue", "black", "white", "black"),
    season = c("all", "cold", "all", "all", "warm", "cold"),
    active = c(TRUE, TRUE, FALSE, TRUE, TRUE, TRUE)
  )
  outfits <- generate_outfits(catalog)
  outfits$is_compatible[outfits$outfit_id == "top_all--bottom_all--shoes_warm"] <- FALSE

  expect_equal(nrow(eligible_catalog_outfits(catalog, outfits, "warm")), 0L)
  expect_setequal(
    eligible_catalog_outfits(catalog, outfits, "cold")$outfit_id,
    c("top_all--bottom_all--shoes_cold", "top_cold--bottom_all--shoes_cold")
  )
})

# Tops a through g; top_a has three combinations, the others one each.
recommendation_outfit_fixture <- function() {
  tibble::tibble(
    outfit_id = c("a_one", "a_two", "a_three", paste0(letters[2:7], "_one")),
    top_item_id = paste0("top_", c("a", "a", "a", letters[2:7])),
    bottom_item_id = c("bottom_one", "bottom_two", "bottom_three", rep("bottom_one", 6)),
    shoes_item_id = "shoes_one"
  )
}

six_worn_tops <- paste0("top_", letters[1:6])

test_that("the cooldown excludes the six most recently worn tops", {
  result <- select_recommended_outfit(
    recommendation_outfit_fixture(),
    worn_top_ids = six_worn_tops,
    choose_index = choose_first_index
  )

  expect_equal(result$effective_cooldown, 6L)
  expect_equal(result$outfit$top_item_id, "top_g")
})

test_that("the cooldown relaxes one step at a time, down to zero", {
  outfits <- recommendation_outfit_fixture()

  only_f <- select_recommended_outfit(
    dplyr::filter(outfits, top_item_id == "top_f"),
    worn_top_ids = six_worn_tops,
    choose_index = choose_first_index
  )
  only_a <- select_recommended_outfit(
    dplyr::filter(outfits, top_item_id == "top_a"),
    worn_top_ids = "top_a",
    choose_index = choose_first_index
  )

  expect_equal(only_f$effective_cooldown, 5L)
  expect_equal(only_a$effective_cooldown, 0L)
  expect_equal(only_a$outfit$outfit_id, "a_one")
})

test_that("rerolls keep the cycle's fixed cooldown", {
  result <- select_recommended_outfit(
    dplyr::filter(recommendation_outfit_fixture(), top_item_id %in% c("top_d", "top_e")),
    worn_top_ids = paste0("top_", letters[1:5]),
    effective_cooldown = 4L,
    choose_index = choose_first_index
  )

  expect_equal(result$effective_cooldown, 4L)
  expect_equal(result$outfit$top_item_id, "top_e")
})

test_that("rerolls prefer unseen combinations, then reuse the full pool", {
  outfits <- dplyr::filter(
    recommendation_outfit_fixture(),
    top_item_id %in% c("top_a", "top_b")
  )
  reroll <- function(eligible, shown) {
    select_recommended_outfit(
      eligible,
      shown_outfit_ids = shown,
      effective_cooldown = 0L,
      choose_index = choose_first_index
    )$outfit$outfit_id
  }

  expect_equal(reroll(outfits, c("a_one", "a_two", "a_three")), "b_one")
  expect_equal(reroll(outfits, outfits$outfit_id), "a_one")
  expect_equal(reroll(outfits[1, ], "a_one"), "a_one")
})

test_that("selection chooses a top before one of its combinations", {
  candidate_counts <- integer()
  recording_chooser <- function(n, size) {
    candidate_counts <<- c(candidate_counts, n)
    1L
  }

  select_recommended_outfit(
    dplyr::filter(recommendation_outfit_fixture(), top_item_id %in% c("top_a", "top_b")),
    choose_index = recording_chooser
  )

  expect_equal(candidate_counts, c(2L, 3L))
})

test_that("an empty eligible set gives a clear error", {
  expect_error(
    select_recommended_outfit(recommendation_outfit_fixture()[0, ]),
    "No compatible, active outfits"
  )
})
