# Rscript --vanilla daemon.R <project> [port] [library directory]
local({
  args <- commandArgs(trailingOnly = TRUE)
  if (length(args) < 1L || length(args) > 3L) stop("Supply <project> [port] [library]")
  if (length(args) == 3L) .libPaths(c(normalizePath(args[[3L]], mustWork = TRUE), .libPaths()))
  library(RBridge)
  secret_path <- Sys.getenv("RBRIDGE_TOKEN_FILE")
  secret <- if (nzchar(secret_path)) trimws(readLines(secret_path, n = 1L, warn = FALSE)) else NULL
  bridge_serve(port = if (length(args) >= 2L) as.integer(args[[2L]]) else 18768L,
               project = args[[1L]], token = secret)
})
