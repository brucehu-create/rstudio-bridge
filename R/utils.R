# rstudio-bridge: R/utils.R
# Cross-platform utility functions

# Default agent bridge port
BRIDGE_DEFAULT_PORT <- 8765L

#' Install the bridge startup script to the user's .Rprofile
#'
#' Writes (or appends) the bridge autostart block to the appropriate
#' .Rprofile location for the current platform. On Windows the path is
#' `~/Documents/.Rprofile`; on macOS/Linux it is `~/.Rprofile`.
#'
#' @param path Character. Override the default .Rprofile path.
#' @return Invisibly returns the path where the script was written.
#' @export
install_bridge <- function(path = NULL) {
  if (is.null(path)) {
    path <- .find_rprofile()
  }

  startup_block <- .bridge_startup_block()

  # Read existing content if file exists
  existing <- character(0)
  if (file.exists(path)) {
    existing <- readLines(path, warn = FALSE)
  }

  # Check if bridge is already installed
  if (any(grepl("# ── RStudio Agent Bridge ──", existing, fixed = TRUE))) {
    message("Bridge is already installed in ", path)
    return(invisible(path))
  }

  # Append or create
  if (length(existing) > 0 && nchar(existing[length(existing)]) > 0) {
    writeLines(c(existing, "", startup_block), path)
  } else {
    writeLines(startup_block, path)
  }

  message("Bridge installed to ", path)
  message("Restart RStudio to activate the bridge.")
  invisible(path)
}

#' Uninstall the bridge startup script from .Rprofile
#' @export
uninstall_bridge <- function() {
  path <- .find_rprofile()
  if (!file.exists(path)) {
    message("No .Rprofile found at ", path)
    return(invisible(NULL))
  }
  lines <- readLines(path, warn = FALSE)
  # Find and remove the bridge block
  start_idx <- which(grepl("# ── RStudio Agent Bridge ──", lines, fixed = TRUE))
  if (length(start_idx) == 0) {
    message("Bridge not found in ", path)
    return(invisible(NULL))
  }
  end_idx <- which(grepl("# ── End Bridge ──", lines, fixed = TRUE))
  if (length(end_idx) == 0) end_idx <- length(lines)

  lines <- lines[-seq(start_idx, end_idx)]
  writeLines(lines, path)
  message("Bridge removed from ", path)
  invisible(path)
}

#' Check if the bridge is currently running
#' @export
bridge_status <- function() {
  path <- .find_rprofile()
  installed <- FALSE
  if (file.exists(path)) {
    lines <- readLines(path, warn = FALSE)
    installed <- any(grepl("# ── RStudio Agent Bridge ──", lines, fixed = TRUE))
  }
  list(
    installed = installed,
    rprofile_path = path,
    default_port = BRIDGE_DEFAULT_PORT,
    r_version = as.character(getRversion()),
    platform = .Platform$OS.type
  )
}

# ── Internal helpers ──

.find_rprofile <- function() {
  if (.Platform$OS.type == "windows") {
    file.path(Sys.getenv("USERPROFILE"), "Documents", ".Rprofile")
  } else {
    file.path("~", ".Rprofile")
  }
}

.bridge_startup_block <- function() {
  c(
    "# ── RStudio Agent Bridge ──",
    "# Auto-started at RStudio launch. To disable:",
    "#   rstudio_bridge::uninstall_bridge()",
    "local({",
    '  for (pkg in c("httpuv", "jsonlite")) {',
    '    if (!requireNamespace(pkg, quietly = TRUE)) install.packages(pkg, quiet = TRUE)',
    "  }",
    '  if (!requireNamespace("httpuv", quietly = TRUE)) return() # fallback',
    "  server <- NULL",
    "  app <- list(call = function(req) {",
    '    path <- req$PATH_INFO',
    '    cors <- list("Access-Control-Allow-Origin" = "*",',
    '                "Access-Control-Allow-Headers" = "Content-Type")',
    "    # CORS",
    '    if (req$REQUEST_METHOD == "OPTIONS") return(list(status = 200L, headers = cors, body = ""))',
    "    # POST /eval",
    '    if (path == "/eval" && req$REQUEST_METHOD == "POST") {',
    "      result <- tryCatch({",
    "        body_text <- rawToChar(req$rook.input$read(-1))",
    "        parsed <- jsonlite::fromJSON(body_text)",
    "        code <- parsed$code",
    "        # Audit trail",
    "        timestamp <- format(Sys.time(), \"%Y-%m-%d %H:%M:%S\")",
    '        cat(paste0("\\n# [", timestamp, "]\\n", code, "\\n"),',
    '            file = file.path(getwd(), "agent_code_history.R"),',
    '            append = TRUE)',
    "        out <- capture.output(eval(parse(text = code), envir = .GlobalEnv))",
    "        list(success = TRUE, output = out)",
    "      }, error = function(e) list(success = FALSE, output = conditionMessage(e)))",
    '      return(list(status = 200L, headers = c(list("Content-Type" = "application/json"), cors),',
    "                  body = jsonlite::toJSON(result, auto_unbox = TRUE, force = TRUE)))",
    "    }",
    "    # GET /ping",
    '    if (path == "/ping") return(list(status = 200L, headers = list("Content-Type" = "text/plain"), body = "pong"))',
    "    # GET /objects",
    '    if (path == "/objects") {',
    '      obs <- ls(.GlobalEnv)',
    "      info <- lapply(obs, function(n) {",
    '        o <- get(n, envir = .GlobalEnv)',
    '        entry <- list(name = n)',
    '        if (inherits(o, "Seurat")) { entry$type <- "Seurat"; entry$cells <- ncol(o); entry$features <- nrow(o) }',
    '        else if (is.data.frame(o)) { entry$type <- "data.frame"; entry$rows <- nrow(o); entry$cols <- ncol(o) }',
    '        else { entry$type <- class(o)[1] }',
    "        entry",
    "      })",
    '      return(list(status = 200L, headers = c(list("Content-Type" = "application/json"), cors),',
    "                  body = jsonlite::toJSON(info, auto_unbox = TRUE, force = TRUE)))",
    "    }",
    '    list(status = 404L, headers = cors, body = "404")',
    "  })",
    '  server <<- httpuv::startServer("127.0.0.1", 8765L, app)',
    '  packageStartupMessage("RStudio Agent Bridge ready on http://127.0.0.1:8765")',
    "})",
    "# ── End Bridge ──"
  )
}
