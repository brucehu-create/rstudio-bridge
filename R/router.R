.rb_get <- function(state, path, query) {
  if (path == "/ping") return(.rb_plain("pong"))
  if (path == "/session") return(.rb_reply(.rb_session(state)))
  if (path == "/objects") return(.rb_reply(.rb_objects(state)))
  if (startsWith(path, "/data/"))
    return(.rb_preview(state, httpuv::decodeURIComponent(substring(path, 7L)), .rb_query(query)))
  if (path == "/guide") return(.rb_plain(.rb_guide(state)))
  if (path == "/source") return(.rb_plain(.rb_read(state$source)))
  if (path == "/code") return(.rb_plain(.rb_read(state$history)))
  if (path == "/history") {
    content <- .rb_read(state$history)
    return(.rb_reply(list(file = state$history, content = content,
                          lines = length(strsplit(content, "\n", fixed = TRUE)[[1L]]),
                          truncated = file.exists(state$history) && file.size(state$history) > 1048576L)))
  }
  if (path == "/audit") return(.rb_plain(.rb_read(state$audit)))
  if (path == "/jobs") return(.rb_reply(.rb_jobs(state)))
  if (startsWith(path, "/jobs/"))
    return(.rb_reply(.rb_job_info(.rb_job(state, substring(path, 7L)), TRUE)))
  if (startsWith(path, "/plots/")) return(.rb_image(state, substring(path, 8L)))
  if (startsWith(path, "/requests/")) {
    id <- substring(path, 11L)
    if (!nzchar(id) || !exists(id, state$requests, inherits = FALSE))
      .rb_fail(404, "Unknown request in this session")
    return(.rb_reply(state$requests[[id]]))
  }
  .rb_fail(404, "Unknown resource")
}

.rb_change <- function(state, path, payload, id, client) {
  if (path == "/eval") return(.rb_execute(state, payload, id, client))
  if (path %in% c("/attach", "/annotate"))
    return(.rb_assign(state, payload, annotate = path == "/annotate"))
  if (path == "/jobs") return(.rb_submit(state, payload, id, client))
  if (grepl("^/jobs/[0-9a-f]{32}/cancel$", path))
    return(.rb_cancel(.rb_job(state, sub("/cancel$", "", substring(path, 7L)))))
  if (path == "/shutdown" && state$mode == "daemon") {
    if (length(.rb_running(state))) .rb_fail(409, "Wait for or cancel running jobs first")
    state$shutdown <- TRUE
    return(list(success = TRUE, output = I("Stopping daemon")))
  }
  .rb_fail(404, "Unknown action")
}

.rb_post <- function(state, path, req) {
  if (state$shutdown || !is.null(state$active)) .rb_fail(409, "Session is busy or stopping")
  if (!identical(req$HTTP_X_BRIDGE_SESSION, state$id))
    .rb_fail(409, "Session changed or missing. Verify GET /session first.")
  expected <- req$HTTP_X_BRIDGE_REVISION
  if (!is.null(expected) && !identical(expected, as.character(state$revision)))
    .rb_fail(409, "The session has changed. Refresh before writing.")
  id <- .rb_default(req$HTTP_X_REQUEST_ID, .rb_id())
  client <- .rb_default(req$HTTP_X_BRIDGE_CLIENT, "local")
  if (!grepl("^[a-zA-Z0-9_.-]{1,80}$", id) || !grepl("^[a-zA-Z0-9_.-]{1,64}$", client))
    .rb_fail(400, "Invalid request id or client label")
  if (exists(id, state$requests, inherits = FALSE))
    .rb_fail(409, "Duplicate request id. Check GET /requests/{id} before submitting again.")
  payload <- .rb_read_body(req)
  result <- .rb_transaction(state, path, payload, id, client)
  .rb_reply(result$value, result$status)
}

# A chat approval runs on the R thread. Calling the HTTP listener from the
# same thread would deadlock. Share its audit, request and revision handling.
.rb_transaction <- function(state, path, payload, id, client) {
  if (state$shutdown || !is.null(state$active)) .rb_fail(409, "Session is busy or stopping")
  entry <- list(request_id = id, client = client, action = path, status = "running")
  if (path %in% c("/attach", "/annotate"))
    entry$name <- .rb_text(payload[["name"]], "name", max_bytes = 512L)
  .rb_audit(state, entry)
  state$active <- id
  on.exit(state$active <- NULL, add = TRUE)
  state$requests[[id]] <- entry
  started <- .rb_now()
  code <- 200L
  result <- tryCatch(.rb_change(state, path, payload, id, client),
    error = function(err) {
      code <<- .rb_default(err$status, 500L)
      list(success = FALSE, error = conditionMessage(err), output = I(character()))
    })
  if (path == "/eval" || isTRUE(result$success)) state$revision <- state$revision + 1L
  entry$status <- if (isTRUE(result$success)) "succeeded" else "failed"
  entry$elapsed_ms <- round((.rb_now() - started) * 1000)
  entry$revision <- state$revision
  entry$job_id <- result$job_id
  entry$new_variables <- result$new_variables
  entry$removed_variables <- result$removed_variables
  entry$replaced <- result$replaced
  state$requests[[id]] <- entry
  result$request_id <- id
  result$revision <- state$revision
  result$elapsed_ms <- entry$elapsed_ms
  tryCatch(.rb_audit(state, entry), error = function(err)
    result$audit_error <<- conditionMessage(err))
  list(value = result, status = code)
}

.rb_app <- function(state, token) {
  force(state)
  force(token)
  # Restrict the service to non-browser clients on a loopback endpoint.
  authorize <- function(req) {
    if (!is.null(req$HTTP_ORIGIN)) return(.rb_error("Browser origins are disabled", 403L))
    if (!identical(req$HTTP_X_TOKEN, token)) return(.rb_error("Unauthorized", 401L))
    size <- suppressWarnings(as.numeric(req$CONTENT_LENGTH))
    if (length(size) && !is.na(size) && size > .rb_limit)
      return(.rb_error("Body exceeds 2 MiB", 413L))
    NULL
  }
  list(onHeaders = authorize, call = function(req) {
    tryCatch({
      failure <- authorize(req)
      if (!is.null(failure)) return(failure)
      if (!is.null(req$HTTP_X_BRIDGE_SESSION) && !identical(req$HTTP_X_BRIDGE_SESSION, state$id))
        .rb_fail(409, "Session changed. Check GET /session first.")
      path <- req$PATH_INFO
      if (req$REQUEST_METHOD == "GET") return(.rb_get(state, path, req$QUERY_STRING))
      if (req$REQUEST_METHOD == "POST") return(.rb_post(state, path, req))
      .rb_fail(405, "Unsupported method")
    }, rbridge_error = function(err) .rb_error(conditionMessage(err), err$status),
       error = function(err) .rb_error(conditionMessage(err), 500L))
  })
}
