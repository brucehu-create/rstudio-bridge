library(RBridge)
stopifnot(!bridge_status()$running)
local({
  folder <- tempfile("RBridge-library-")
  dir.create(folder)
  port <- httpuv::randomPort()
  handle <- start_bridge(port, project = folder, open_source = FALSE, quiet = TRUE)
  on.exit(stop_bridge(force = TRUE))
  info <- bridge_status()
  stopifnot(info$running, info$port == port, length(info$session_id) == 1L,
            file.exists(info$token_file), !file.exists(file.path(folder, ".Rprofile")),
            file.exists(system.file("python", "rbridge_client.py", package = "RBridge")),
            file.exists(system.file("exec", "daemon.R", package = "RBridge")),
            file.exists(system.file("rstudio", "addins.dcf", package = "RBridge")))
  stopifnot(is.list(bridge_objects()), file.exists(bridge_guide()))
  if (info$has_jobs) {
    job_id <- bridge_submit("cat('bridge job finished')")
    deadline <- Sys.time() + 25
    while (bridge_jobs(job_id)$status == "running" && Sys.time() < deadline) Sys.sleep(0.1)
    job <- bridge_jobs(job_id)
    if (!identical(job$status, "succeeded")) stop(job$status, ": ", job$stderr)
    stopifnot(identical(job$status, "succeeded"),
              grepl("bridge job finished", job$stdout, fixed = TRUE))
  }
  stopifnot(stop_bridge(handle), !bridge_status()$running,
            !file.exists(info$token_file), !stop_bridge())
  other_handle <- start_bridge(port, project = folder, open_source = FALSE, quiet = TRUE)
  stopifnot(!identical(other_handle$session_id, handle$session_id),
            inherits(try(stop_bridge(handle), silent = TRUE), "try-error"),
            bridge_status()$running)
  stopifnot(stop_bridge(other_handle))
})
