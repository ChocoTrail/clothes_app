# Run from the project root in an interactive R session:
#   source("scripts/publish_catalog.R")
#   publish_catalog(target = "local")               # preview
#   publish_catalog(target = "local", write = TRUE) # publish

source(file.path("R", "config.R"))
source(file.path("R", "database.R"))
source(file.path("scripts", "lib", "catalog_io.R"))
source(file.path("scripts", "lib", "catalog_validation.R"))
source(file.path("scripts", "lib", "compatibility.R"))

publish_catalog <- function(
  target = c("local", "motherduck"),
  write = FALSE,
  raw_catalog = NULL,
  connection = NULL
) {
  target <- match.arg(target)

  if (is.null(raw_catalog)) {
    message("Reading the Google Sheet in read-only mode...")
    raw_catalog <- read_catalog_sheet()
  }

  validation <- validate_catalog(raw_catalog)

  if (nrow(validation$issues) > 0L) {
    print(validation$issues, n = Inf)
  }

  if (catalog_has_errors(validation)) {
    stop(
      "Catalog validation failed. Correct the reported Sheet values and preview again.",
      call. = FALSE
    )
  }

  message("Catalog validation passed.")
  validation$data |>
    dplyr::count(category, active, name = "items") |>
    dplyr::arrange(category, dplyr::desc(active)) |>
    print(n = Inf)

  outfits <- generate_outfits(validation$data)
  message("Compatibility preview:")
  print(summarize_compatibility(outfits), n = Inf)

  if (is.null(connection)) {
    message("Connecting to the ", target, " database...")
    connection <- db_connect_app(target)
    on.exit(db_disconnect(connection), add = TRUE)
  }

  publication_plan <- build_catalog_publish_plan(
    connection,
    validation$data,
    outfits
  )

  if (nrow(publication_plan$issues) > 0L) {
    print(publication_plan$issues, n = Inf)
  }

  if (catalog_has_errors(publication_plan)) {
    stop("Publication preview failed its existing-catalog checks.", call. = FALSE)
  }

  message("Publication plan for ", target, ":")
  print(publication_plan$summary, n = Inf)
  message("Protected application state (read only):")
  print(publication_plan$protected_counts, n = Inf)

  receipt <- NULL
  if (isTRUE(write)) {
    receipt <- publish_catalog_transaction(connection, validation$data, outfits)
    message(
      "Catalog publication committed to ", target,
      " with ID ", receipt$publication_id, "."
    )
  } else {
    message("Dry run passed. Nothing was written to ", target, ".")
  }

  invisible(list(
    catalog = validation$data,
    outfits = outfits,
    publication_plan = publication_plan,
    receipt = receipt
  ))
}
