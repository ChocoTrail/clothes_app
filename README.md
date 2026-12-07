# Clothes App

A mobile-first R Shiny app that recommends one compatible work outfit from a
personal wardrobe. It remembers the weather mode, keeps one active
recommendation stable across sessions, supports rerolls, and records confirmed
outfits in a wear history.

The production app runs on Posit Connect Cloud, stores its state in MotherDuck,
and republishes automatically from the `main` branch of
[`ChocoTrail/clothes_app`](https://github.com/ChocoTrail/clothes_app).

## How it works

1. A private Google Sheet is the editable clothing catalog.
2. `scripts/publish_catalog.R` validates the Sheet, generates every
   top-bottom-shoes combination, applies the compatibility rules, and publishes
   the catalog to local DuckDB or MotherDuck.
3. The Shiny app reads the published catalog and stores the weather mode and
   recommendation history in the same database.

The app never edits the Sheet, and publishing never touches settings or
history. Product behavior and design decisions are in [`DESIGN.md`](DESIGN.md).

## Quick start

Requires R 4.6.1 and [`rv`](https://a2-ai.github.io/rv-docs/intro/installation/).
From the project root:

```sh
rv sync --locked
Rscript scripts/initialize_database.R --local
Rscript tests/testthat.R
```

Then populate the local catalog from an interactive R session (this needs
Google authorization for the private Sheet) and run the app:

```r
source("scripts/publish_catalog.R")
publish_catalog(target = "local")               # preview
publish_catalog(target = "local", write = TRUE) # publish

shiny::runApp()
```

The app uses the ignored `output/clothes_app_local.duckdb` file unless
`CLOTHES_APP_DATABASE_TARGET=motherduck` is set. For MotherDuck access, copy
`.Renviron.example` to `.Renviron` and add the token.

## Where things live

- Compatibility rules: `scripts/lib/compatibility.R`
- Catalog validation: `scripts/lib/catalog_validation.R`
- Recommendation algorithm: `R/recommendation.R`
- Persistent state transitions: `R/recommendation_state.R`
- Shiny behavior: `R/app_server.R`
- UI components and layout: `R/ui_components.R` and `R/app_ui.R`
- Styling: `www/styles.css`
- Database objects: `db/schema.sql`
- Non-secret constants, including the cooldown length: `R/config.R`

## Documentation

- [`DESIGN.md`](DESIGN.md): product behavior, architecture, and design
  decisions
- [`docs/data-contract.md`](docs/data-contract.md): Google Sheet and database
  fields
- [`docs/operations.md`](docs/operations.md): publishing the catalog,
  deploying, the iPhone Home Screen, and troubleshooting
