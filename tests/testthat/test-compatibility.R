test_that("generator creates every combination with stable IDs", {
  catalog <- compatibility_catalog_fixture()
  catalog$active[catalog$item_id == "top_black"] <- FALSE

  outfits <- generate_outfits(catalog)

  expect_equal(nrow(outfits), 8L)
  expect_equal(dplyr::n_distinct(outfits$outfit_id), 8L)
  expect_true("top_black" %in% outfits$top_item_id)
  expect_identical(generate_outfits(catalog[nrow(catalog):1L, ]), outfits)
})

test_that("each rule excludes only its color pairing", {
  catalog <- test_items(
    c(
      "top_black", "top_silver", "top_gray", "top_purple", "top_white",
      "bottom_darkblue", "bottom_khaki", "bottom_gray", "bottom_frenchroast",
      "shoes_gray", "shoes_black"
    ),
    rep(c("top", "bottom", "shoes"), c(5, 4, 2)),
    c(
      "black", "silver", "gray", "purple", "white",
      "darkblue", "khaki", "gray", "frenchroast",
      "gray", "black"
    )
  )
  reasons <- compatibility_reasons
  expected <- tibble::tribble(
    ~top_item_id, ~bottom_item_id, ~shoes_item_id, ~expected_reason,
    "top_black", "bottom_darkblue", "shoes_black", reasons$black_top_darkblue_bottom,
    "top_silver", "bottom_khaki", "shoes_black", reasons$silver_or_gray_top_khaki_or_gray_bottom,
    "top_gray", "bottom_gray", "shoes_black", reasons$silver_or_gray_top_khaki_or_gray_bottom,
    "top_white", "bottom_khaki", "shoes_gray", reasons$gray_shoes_khaki_bottom,
    "top_purple", "bottom_frenchroast", "shoes_black", reasons$purple_top_frenchroast_bottom,
    "top_white", "bottom_darkblue", "shoes_black", NA,
    "top_silver", "bottom_darkblue", "shoes_black", NA,
    "top_white", "bottom_gray", "shoes_black", NA,
    "top_black", "bottom_frenchroast", "shoes_black", NA,
    "top_purple", "bottom_darkblue", "shoes_black", NA
  )

  checked <- expected |>
    dplyr::inner_join(
      generate_outfits(catalog),
      by = c("top_item_id", "bottom_item_id", "shoes_item_id")
    )

  expect_equal(nrow(checked), nrow(expected))
  expect_identical(checked$exclusion_reason, checked$expected_reason)
  expect_identical(checked$is_compatible, is.na(checked$expected_reason))
})
