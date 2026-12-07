clothes_app_config <- list(
  spreadsheet_id = "1bJhNJWLV1vdM4jDoC6T2lUOMbBhPdkywE5tSejeauN0",
  spreadsheet_tab = "data",
  motherduck_database = "choco_trail",
  database_schema = "clothes_app",
  local_database_path = file.path("output", "clothes_app_local.duckdb"),
  display_timezone = "America/Los_Angeles",
  settings_id = "singleton",
  weather_modes = c("warm", "cold"),
  recommendation_cooldown = 6L
)

app_database_target <- function() {
  target <- Sys.getenv("CLOTHES_APP_DATABASE_TARGET", unset = "local")

  if (!target %in% c("local", "motherduck")) {
    stop(
      "CLOTHES_APP_DATABASE_TARGET must be local or motherduck.",
      call. = FALSE
    )
  }

  target
}

motherduck_token <- function() {
  token <- Sys.getenv("MOTHERDUCK_TOKEN", unset = "")

  if (!nzchar(token)) {
    stop(
      "MOTHERDUCK_TOKEN is required for a MotherDuck connection. ",
      "Set it in the local environment or deployment secrets.",
      call. = FALSE
    )
  }

  token
}
