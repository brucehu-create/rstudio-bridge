.onLoad <- function(libname, pkgname) .rb_platform()

.onUnload <- function(libpath) {
  if (!is.null(.rb_registry$chat)) try(bridge_chat_stop(), silent = TRUE)
  if (!is.null(.rb_registry$current)) try(stop_bridge(force = TRUE), silent = TRUE)
}

.rb_current <- function() {
  if (is.null(.rb_registry$current)) stop("RBridge is stopped. Call start_bridge() first.")
  .rb_registry$current
}

.rb_port <- function(port) .rb_int(port, "port", 1L, 65535L)

.rb_output_file <- function(requested, folder, default, append = FALSE) {
  if (is.null(requested)) return(file.path(folder, default))
  path <- path.expand(.rb_text(requested, "path"))
  if (dir.exists(path) || (file.exists(path) && !append))
    stop("Choose an unused file path: ", path)
  file.path(.rb_path(dirname(path)), basename(path))
}

.rb_open_source <- function(path) {
  if (requireNamespace("rstudioapi", quietly = TRUE) && rstudioapi::isAvailable()) {
    tryCatch(rstudioapi::documentOpen(path, moveCursor = FALSE),
             error = function(err) warning(conditionMessage(err), call. = FALSE))
  }
}

.rb_remove_key <- function(state) {
  # Never remove externally managed credentials or a token from a newer instance.
  if (isTRUE(state$owns_token) && file.exists(state$key_path) &&
      identical(trimws(.rb_read(state$key_path)), state$owned_value)) {
    if (!file.remove(state$key_path)) warning("Remove expired token at ", state$key_path)
  }
  state$owns_token <- FALSE
  state$owned_value <- NULL
  invisible(NULL)
}

.rb_cleanup <- function(state) {
  if (!is.null(state$server) && state$server$isRunning())
    httpuv::stopServer(state$server)
  state$server <- NULL
  .rb_remove_key(state)
}

start_bridge <- function(port = 18765L, host = "127.0.0.1", project = getwd(),
                         token = NULL, state_dir = NULL, max_jobs = 2L,
                         open_source = interactive(), quiet = FALSE,
                         history_file = NULL, source_file = NULL, guide_file = NULL) {
  if (!identical(host, "127.0.0.1")) stop("RBridge binds only to 127.0.0.1.")
  port <- .rb_port(port)
  if (!is.null(.rb_registry$current) && !.rb_registry$current$server$isRunning())
    stop_bridge()
  if (!is.null(.rb_registry$current))
    stop("This R process already has an active bridge. See bridge_status().")
  if (!is.null(token)) {
    if (!.rb_scalar(token) || !grepl("^[!-~]{32,512}$", token))
      stop("Provide a 32-512 character printable ASCII token without spaces, or leave token=NULL.")
    token <- as.character(token)
  }
  project <- .rb_path(project)
  if (!dir.exists(project)) stop("Project must be an existing directory.")
  state <- new.env(parent = emptyenv())
  state$mode <- if (identical(Sys.getenv("RSTUDIO"), "1") && interactive()) "rstudio" else "session"
  state$id <- .rb_id()
  state$port <- port
  state$project <- project
  state$started <- .rb_time()
  state$active <- NULL
  state$shutdown <- FALSE
  state$revision <- 0L
  state$descriptions <- new.env(parent = emptyenv())
  state$requests <- new.env(parent = emptyenv())
  state$jobs <- new.env(parent = emptyenv())
  state$max_jobs <- .rb_int(max_jobs, "max_jobs", 1, 16)
  state$has_jobs <- requireNamespace("processx", quietly = TRUE) &&
    utils::packageVersion("processx") >= "3.8.0"
  storage <- .rb_dir(.rb_default(state_dir, file.path(project, ".rbridge")))
  if (!file.exists(file.path(storage, ".gitignore")))
    .rb_write(file.path(storage, ".gitignore"), "*\n")
  root <- .rb_dir(file.path(storage, paste0("port-", port)))
  state$key_path <- if (is.null(token)) file.path(root, "token") else NULL
  state$folder <- .rb_dir(file.path(root, "sessions", state$id))
  state$plots <- .rb_dir(file.path(state$folder, "plots"))
  state$history <- .rb_output_file(history_file, state$folder, "agent_code_history.R", TRUE)
  state$source <- .rb_output_file(source_file, state$folder, "agent_code.R", TRUE)
  state$guide <- .rb_output_file(guide_file, state$folder, "environment_guide.md")
  state$audit <- file.path(state$folder, "audit.jsonl")
  if (anyDuplicated(c(state$key_path, state$history, state$source, state$guide, state$audit)))
    stop("Output paths must be distinct.")
  auto <- is.null(token)
  if (auto) token <- .rb_id(32L)
  complete <- FALSE
  on.exit(if (!complete) .rb_cleanup(state), add = TRUE)
  state$server <- httpuv::startServer(host, port, .rb_app(state, token))
  if (auto) {
    state$owned_value <- token
    state$owns_token <- TRUE
    .rb_write(state$key_path, paste0(token, "\n"))
    Sys.chmod(state$key_path, "0600")
    reg.finalizer(state, .rb_remove_key, onexit = TRUE)
  }
  for (path in c(state$history, state$source))
    .rb_write(path, paste0("# RBridge ", state$id, " ", state$started, "\n"), append = TRUE)
  .rb_audit(state, list(action = "start", project = project, pid = Sys.getpid()))
  state$handle <- structure(list(session_id = state$id, port = port,
                                 project = project, token_file = state$key_path),
                            class = "rbridge_handle")
  if (open_source) .rb_open_source(state$source)
  .rb_registry$current <- state
  complete <- TRUE
  if (!quiet) message("RBridge ", .rb_version, " | http://127.0.0.1:", port, "\n",
                      "Project  ", project, "\nSession  ", state$id, "\nToken    ",
                      .rb_default(state$key_path, "externally managed"))
  invisible(state$handle)
}

stop_bridge <- function(server = NULL, force = FALSE) {
  state <- .rb_registry$current
  if (is.null(state)) return(invisible(FALSE))
  if (!is.null(server) && !identical(server, state$handle)) stop("Stale or invalid bridge handle.")
  if (!is.null(state$active)) stop("A request is still executing.")
  running <- .rb_running(state)
  if (length(running) && !force) stop("Jobs are still running. Wait or use stop_bridge(force=TRUE).")
  for (job in running) if (job$process$is_alive()) .rb_cancel(job)
  .rb_cleanup(state)
  .rb_registry$current <- NULL
  try(.rb_audit(state, list(action = "stop")), silent = TRUE)
  invisible(TRUE)
}

bridge_status <- function() {
  state <- .rb_registry$current
  info <- if (is.null(state)) list(running = FALSE, version = .rb_version) else
    c(list(running = state$server$isRunning(), token_file = state$key_path, active_jobs = length(.rb_running(state))),
      .rb_session(state))
  structure(info, class = "rbridge_status")
}

print.rbridge_handle <- function(x, ...) {
  cat("RBridge | http://127.0.0.1:", x$port, "\n", x$project, "\n", sep = "")
  invisible(x)
}

print.rbridge_status <- function(x, ...) {
  if (x$running) {
    cat("RBridge ", x$version, " | ", x$mode, " | http://127.0.0.1:", x$port,
        "\nProject  ", x$project, "\nWorking  ", x$cwd, "\nSession  ", x$session_id,
        "\nToken    ", .rb_default(x$token_file, "externally managed"),
        "\nJobs     ", x$active_jobs, "\nLogs     ", x$session_dir, "\n", sep = "")
  } else cat("RBridge ", x$version, " | stopped\n", sep = "")
  invisible(x)
}

bridge_objects <- function() .rb_objects(.rb_current())

bridge_guide <- function() {
  state <- .rb_current()
  .rb_guide(state)
  state$guide
}

bridge_jobs <- function(id = NULL) {
  state <- .rb_current()
  if (is.null(id)) .rb_jobs(state) else .rb_job_info(.rb_job(state, id), TRUE)
}

bridge_submit <- function(code) {
  state <- .rb_current()
  info <- .rb_submit(state, list(code = code), .rb_id(), "R")
  .rb_audit(state, list(action = "submit", client = "R", job_id = info$job_id))
  info$job_id
}

bridge_cancel <- function(id) {
  state <- .rb_current()
  info <- .rb_cancel(.rb_job(state, id))
  .rb_audit(state, list(action = "cancel", client = "R", job_id = info$job_id))
  invisible(info)
}

bridge_serve <- function(port = 18768L, project = getwd(), token = NULL,
                         state_dir = NULL, max_jobs = 2L, quiet = FALSE) {
  if (interactive()) stop("Use start_bridge() in interactive R.")
  # Keep file-based jobs and synchronous daemon requests in the same project.
  old_dir <- setwd(.rb_path(project))
  on.exit(setwd(old_dir), add = TRUE)
  handle <- start_bridge(port = port, project = getwd(), token = token, state_dir = state_dir,
                         max_jobs = max_jobs, open_source = FALSE, quiet = quiet)
  state <- .rb_current()
  state$mode <- "daemon"
  on.exit(stop_bridge(handle, force = TRUE), add = TRUE, after = FALSE)
  while (!state$shutdown) httpuv::service(100L)
  httpuv::service(50L)
  invisible(NULL)
}

bridge_addin <- function() {
  if (!requireNamespace("rstudioapi", quietly = TRUE) || !rstudioapi::isAvailable())
    stop("This addin requires RStudio and rstudioapi.")
  status <- bridge_status()
  if (status$running) {
    if (rstudioapi::showQuestion("RBridge", paste0("Port ", status$port, "   |   ",
          status$active_jobs, " active jobs\n", status$project), "Stop bridge", "Keep running"))
      stop_bridge()
  } else if (rstudioapi::showQuestion("RBridge", paste0("Start RBridge in ", getwd(),
      "?\nOnly share the token with a trusted local client."), "Start bridge", "Cancel")) {
    start_bridge()
  }
  invisible(NULL)
}
