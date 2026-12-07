db_connect_local <- function(dbdir = ":memory:") {
  DBI::dbConnect(duckdb::duckdb(), dbdir = dbdir)
}

db_connect_local_app <- function(config = clothes_app_config) {
  database_path <- config$local_database_path
  dir.create(dirname(database_path), recursive = TRUE, showWarnings = FALSE)
  db_connect_local(database_path)
}

db_connect_motherduck <- function(config = clothes_app_config) {
  token <- motherduck_token()
  prior_extension_token <- Sys.getenv("motherduck_token", unset = NA_character_)

  # The extension reads its token from this lowercase variable; expose it only
  # while attaching, then restore the prior process environment.
  on.exit({
    if (is.na(prior_extension_token)) {
      Sys.unsetenv("motherduck_token")
    } else {
      Sys.setenv(motherduck_token = prior_extension_token)
    }
  }, add = TRUE)

  Sys.setenv(motherduck_token = token)
  connection <- db_connect_local()

  tryCatch(
    {
      database_identifier <- DBI::dbQuoteIdentifier(
        connection,
        config$motherduck_database
      )

      DBI::dbExecute(connection, "INSTALL motherduck")
      DBI::dbExecute(connection, "LOAD motherduck")
      DBI::dbExecute(
        connection,
        sprintf(
          "ATTACH 'md:%s' AS %s",
          config$motherduck_database,
          database_identifier
        )
      )
      DBI::dbExecute(connection, paste("USE", database_identifier))
      connection
    },
    error = function(error) {
      db_disconnect(connection)
      stop(
        "Could not connect to MotherDuck: ",
        conditionMessage(error),
        call. = FALSE
      )
    }
  )
}

db_connect_app <- function(target = app_database_target()) {
  switch(
    target,
    local = db_connect_local_app(),
    motherduck = db_connect_motherduck()
  )
}

db_disconnect <- function(connection) {
  if (!is.null(connection) && DBI::dbIsValid(connection)) {
    DBI::dbDisconnect(connection)
  }

  invisible(NULL)
}

db_table_name <- function(
  connection,
  table,
  config = clothes_app_config
) {
  as.character(
    DBI::dbQuoteIdentifier(
      connection,
      DBI::Id(schema = config$database_schema, table = table)
    )
  )
}

db_new_uuid <- function(connection) {
  DBI::dbGetQuery(
    connection,
    "SELECT CAST(uuid() AS VARCHAR) AS id"
  )$id[[1]]
}

initialize_database_schema <- function(
  connection,
  schema_path = file.path("db", "schema.sql")
) {
  schema_sql <- paste(readLines(schema_path, warn = FALSE), collapse = "\n")
  DBI::dbExecute(connection, schema_sql)
  invisible(connection)
}

database_contract_summary <- function(
  connection,
  config = clothes_app_config
) {
  list(
    objects = DBI::dbGetQuery(
      connection,
      paste(
        "SELECT table_name, table_type",
        "FROM information_schema.tables",
        "WHERE table_schema = ?",
        "ORDER BY table_name"
      ),
      params = list(config$database_schema)
    ),
    settings = DBI::dbGetQuery(
      connection,
      sprintf(
        paste(
          "SELECT settings_id, weather_mode, active_recommendation_id,",
          "state_version FROM %s"
        ),
        db_table_name(connection, "app_settings", config)
      )
    )
  )
}
