.rb_job_info <- function(job, logs = FALSE) {
  running <- job$process$is_alive()
  exit_status <- if (running) NULL else job$process$get_exit_status()
  status <- if (running) "running" else if (job$cancelled) "cancelled" else
    if (isTRUE(exit_status == 0L)) "succeeded" else "failed"
  if (!running && is.null(job$finished)) job$finished <- .rb_time()
  info <- list(job_id = job$id, status = status, pid = job$process$get_pid(),
               started = job$started, finished = job$finished, exit_code = exit_status,
               directory = job$folder, client = job$client)
  if (logs) {
    info$stdout <- .rb_read(job$stdout, 65536L)
    info$stderr <- .rb_read(job$stderr, 65536L)
  }
  info
}

.rb_job <- function(state, id) {
  if (!grepl("^[0-9a-f]{32}$", id) || !exists(id, state$jobs, inherits = FALSE))
    .rb_fail(404, "Unknown job in this session")
  state$jobs[[id]]
}

.rb_jobs <- function(state) {
  lapply(ls(state$jobs), function(id) .rb_job_info(state$jobs[[id]]))
}

.rb_running <- function(state) {
  Filter(function(job) job$process$is_alive(), as.list(state$jobs))
}

.rb_submit <- function(state, payload, id, client) {
  if (!state$has_jobs) .rb_fail(503, "Install processx >= 3.8.0 to run background jobs")
  if (length(.rb_running(state)) >= state$max_jobs)
    .rb_fail(409, "Concurrent job limit reached")
  code <- .rb_text(payload[["code"]], "code")
  .rb_save_code(state, code, id, client, "independent job")
  job <- new.env(parent = emptyenv())
  job$id <- .rb_id()
  job$folder <- .rb_dir(file.path(state$folder, "jobs", job$id))
  job$stdout <- file.path(job$folder, "stdout.log")
  job$stderr <- file.path(job$folder, "stderr.log")
  job$cancelled <- FALSE
  job$started <- .rb_time()
  job$client <- client
  script <- file.path(job$folder, "job.R")
  .rb_write(script, paste0(code, "\n"))
  # Rscript --vanilla avoids user startup code. Start in the project, with no workspace clone.
  command <- file.path(R.home("bin"), if (.Platform$OS.type == "windows") "Rscript.exe" else "Rscript")
  environment_vars <- Sys.getenv()
  # Child sessions must not run the parent's test harness or reuse its bridge settings.
  environment_vars <- environment_vars[!grepl("^(RBRIDGE_|R_TESTS$)", names(environment_vars))]
  environment_vars["R_LIBS"] <- paste(.libPaths(), collapse = .Platform$path.sep)
  environment_vars["RBRIDGE_JOB_DIR"] <- job$folder
  job$process <- processx::process$new(command, c("--vanilla", "--encoding=UTF-8", script),
    env = environment_vars, wd = state$project, stdout = job$stdout, stderr = job$stderr,
    cleanup = TRUE, cleanup_tree = TRUE, windows_hide_window = TRUE)
  state$jobs[[job$id]] <- job
  c(list(success = TRUE), .rb_job_info(job))
}

.rb_cancel <- function(job) {
  if (!job$process$is_alive()) .rb_fail(409, "Job is already finished")
  job$process$kill_tree()
  job$process$wait(timeout = 3000L)
  if (job$process$is_alive()) .rb_fail(409, "Job did not stop")
  job$cancelled <- TRUE
  c(list(success = TRUE), .rb_job_info(job, TRUE))
}
