.rb_save_code <- function(state, code, id, client, type) {
  block <- sprintf("\n# [%s] %s %s %s\n%s\n", .rb_time(), id, client, type, code)
  .rb_write(state$history, block, append = TRUE)
  if (!identical(state$history, state$source))
    .rb_write(state$source, block, append = TRUE)
}

.rb_capture <- function(code, image_pattern = NULL, lazy_device = FALSE) {
  # A separate connection retains partial output if a later expression fails.
  out_path <- tempfile("console-", fileext = ".txt")
  out_stream <- file(out_path, open = "wt", encoding = "UTF-8")
  original_depth <- sink.number()
  device <- NULL
  previous_device <- getOption("device")
  start_png <- function(...) {
    grDevices::png(image_pattern, width = 1440L, height = 1000L, res = 144L)
    device <<- grDevices::dev.cur()
  }
  restore <- function() {
    if (identical(getOption("device"), start_png)) options(device = previous_device)
    while (sink.number() > original_depth) sink()
    if (!is.null(device) && device %in% grDevices::dev.list()) grDevices::dev.off(device)
    if (!is.null(out_stream)) close(out_stream)
    out_stream <<- NULL
    device <<- NULL
  }
  on.exit({ restore(); unlink(out_path) }, add = TRUE)
  warnings <- messages <- character()
  add_condition <- function(items, condition) {
    if (length(items) < 200L) c(items, substr(sub("[\r\n]+$", "", conditionMessage(condition)),
                                              1L, 4096L)) else items
  }
  error_message <- NULL
  sink(out_stream)
  tryCatch(withCallingHandlers({
    if (!is.null(image_pattern)) {
      # A daemon should never overwrite a project's default Rplots.pdf.
      if (lazy_device) options(device = start_png) else start_png()
    }
    expressions <- parse(text = code, keep.source = FALSE)
    for (expression in expressions) {
      result <- withVisible(eval(expression, envir = .GlobalEnv))
      if (result$visible) {
        if (inherits(result$value, "recordedplot")) grDevices::replayPlot(result$value)
        else print(result$value)
      }
    }
  }, warning = function(condition) {
    warnings <<- add_condition(warnings, condition)
    tryInvokeRestart("muffleWarning")
  }, message = function(condition) {
    messages <<- add_condition(messages, condition)
    tryInvokeRestart("muffleMessage")
  }), error = function(condition) {
    error_message <<- conditionMessage(condition)
  }, interrupt = function(condition) {
    error_message <<- "Interrupted"
  })
  restore()
  output <- .rb_read(out_path)
  list(success = is.null(error_message), error = error_message,
       output = I(strsplit(output, "\r?\n", perl = TRUE)[[1L]]),
       output_truncated = file.size(out_path) > 1048576L,
       warnings = I(warnings), messages = I(messages))
}

.rb_execute <- function(state, payload, id, client) {
  code <- .rb_text(payload[["code"]], "code")
  capture_plot <- isTRUE(payload[["plot"]]) || state$mode == "daemon"
  .rb_save_code(state, code, id, client, "eval")
  before <- .rb_names()
  # Use a server-issued name for files and keep all plot paths inside this session.
  prefix <- if (capture_plot) .rb_id(12L) else NULL
  pattern <- if (capture_plot) file.path(state$plots, paste0(prefix, "-%03d.png")) else NULL
  result <- .rb_capture(code, pattern, lazy_device = state$mode == "daemon" && !isTRUE(payload[["plot"]]))
  after <- .rb_names()
  added <- setdiff(after, before)
  removed <- setdiff(before, after)
  for (name in c(added, removed)) {
    if (exists(name, state$descriptions, inherits = FALSE))
      rm(list = name, envir = state$descriptions)
  }
  result$new_variables <- I(added)
  result$removed_variables <- I(removed)
  bad_names <- added[!grepl("^[a-z][a-z0-9_]{2,}$", added)]
  result$naming_warnings <- I(if (length(bad_names))
    sprintf("Prefer descriptive snake_case for '%s'", bad_names) else character())
  result$plots <- I(if (capture_plot && file.exists(file.path(state$plots, paste0(prefix, "-001.png"))))
    list.files(state$plots, pattern = paste0("^", prefix, "-[0-9]+\\.png$"))
    else character())
  result$partial_effects_possible <- !result$success
  result
}

.rb_image <- function(state, name) {
  if (!grepl("^[0-9a-f]{24}-[0-9]+\\.png$", name)) .rb_fail(404, "Unknown plot")
  path <- file.path(state$plots, name)
  if (!file.exists(path)) .rb_fail(404, "Unknown plot")
  if (file.size(path) > 16777216L) .rb_fail(413, "Plot too large")
  .rb_response(readBin(path, what = "raw", n = file.size(path)), "image/png")
}
