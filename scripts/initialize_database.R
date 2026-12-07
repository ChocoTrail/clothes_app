#!/usr/bin/env Rscript
# Usage: Rscript scripts/initialize_database.R [--local]
# Applies db/schema.sql. Safe to re-run: existing data is preserved.

source(file.path("R", "config.R"))
source(file.path("R", "database.R"))

arguments <- commandArgs(trailingOnly = TRUE)

if (!all(arguments %in% "--local")) {
  stop("Usage: Rscript scripts/initialize_database.R [--local]", call. = FALSE)
}

target <- if ("--local" %in% arguments) "local" else "motherduck"
message("Initializing the ", target, " database...")
connection <- db_connect_app(target)
on.exit(db_disconnect(connection), add = TRUE)

initialize_database_schema(connection)
contract <- database_contract_summary(connection)

message("Database schema is initialized.")
print(contract$objects, row.names = FALSE)
print(contract$settings, row.names = FALSE)
