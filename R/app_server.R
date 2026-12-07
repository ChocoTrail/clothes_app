app_server <- function(input, output, session) {
  connection <- db_connect_app()
  session$onSessionEnded(function() db_disconnect(connection))

  app_state <- shiny::reactiveVal(read_recommendation_state(connection))
  recommendation_visible <- shiny::reactiveVal(FALSE)
  busy <- shiny::reactiveVal(FALSE)
  notice <- shiny::reactiveVal(NULL)

  output$weather_control <- shiny::renderUI({
    weather_mode_control(
      app_state()$settings$weather_mode[[1]],
      busy = busy()
    )
  })

  output$notice <- shiny::renderUI({
    current_notice <- notice()
    if (!is.null(current_notice)) {
      app_notice(current_notice$message, current_notice$type)
    }
  })

  output$decision_view <- shiny::renderUI({
    state <- app_state()

    if (recommendation_visible() && nrow(state$recommendation) == 1L) {
      active_decision_panel(state$recommendation, busy = busy())
    } else {
      empty_decision_panel(state$settings$weather_mode[[1]], busy = busy())
    }
  })

  output$history_view <- shiny::renderUI({
    app_state()

    tryCatch(
      wear_history_panel(read_wear_history(connection)),
      error = function(error) {
        app_notice(
          "Wear history could not be loaded; try reloading the app.",
          type = "error"
        )
      }
    )
  })

  # Runs a state transition from the state the user last saw, then shows the
  # result. A stale transition reloads the current state instead.
  run_transition <- function(
    transition,
    ...,
    success_message,
    error_message,
    success_type = "success",
    reveal = TRUE
  ) {
    state_at_click <- app_state()
    busy(TRUE)
    notice(NULL)
    on.exit(busy(FALSE), add = TRUE)

    result <- tryCatch(
      transition(
        connection,
        ...,
        starting_state_version = state_at_click$settings$state_version[[1]],
        starting_active_recommendation_id =
          state_at_click$settings$active_recommendation_id[[1]]
      ),
      error = function(error) NULL
    )

    if (is.null(result)) {
      notice(list(type = "error", message = error_message))
      return(invisible(NULL))
    }

    app_state(result$state)
    recommendation_visible(reveal && nrow(result$state$recommendation) == 1L)
    notice(
      if (result$stale) {
        list(type = "info", message = "The current state was reloaded.")
      } else {
        list(type = success_type, message = success_message)
      }
    )
  }

  change_weather <- function(weather_mode) {
    if (identical(app_state()$settings$weather_mode[[1]], weather_mode)) {
      return(invisible(NULL))
    }

    run_transition(
      change_weather_mode,
      weather_mode = weather_mode,
      success_message = paste0(
        "Weather changed to ",
        stringr::str_to_sentence(weather_mode),
        ". Choose a new outfit."
      ),
      error_message = "The weather mode could not be changed; try again.",
      success_type = "info",
      reveal = FALSE
    )
  }

  shiny::observeEvent(input$weather_warm, change_weather("warm"), ignoreInit = TRUE)
  shiny::observeEvent(input$weather_cold, change_weather("cold"), ignoreInit = TRUE)

  shiny::observeEvent(input$choose_outfit, {
    run_transition(
      choose_active_recommendation,
      success_message = "Your outfit is ready.",
      error_message = "The outfit could not be saved; try again."
    )
  }, ignoreInit = TRUE)

  shiny::observeEvent(input$reroll_outfit, {
    run_transition(
      reroll_active_recommendation,
      success_message = "Here’s another option.",
      error_message = "Another outfit could not be saved; try again.",
      success_type = "info"
    )
  }, ignoreInit = TRUE)

  shiny::observeEvent(input$confirm_outfit, {
    if (!busy()) {
      shiny::showModal(wear_date_modal(current_display_date()))
    }
  }, ignoreInit = TRUE)

  shiny::observeEvent(input$save_worn_outfit, {
    worn_on <- tryCatch(
      validate_worn_on(input$worn_on),
      error = function(error) NULL
    )

    if (is.null(worn_on)) {
      shiny::showNotification("Choose today or an earlier date.", type = "error")
      return()
    }

    shiny::removeModal()
    run_transition(
      confirm_worn_recommendation,
      worn_on = worn_on,
      success_message = "Your choice was saved.",
      error_message = "The outfit could not be marked as worn; try again."
    )
  }, ignoreInit = TRUE)
}
