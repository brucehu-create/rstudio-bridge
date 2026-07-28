# rstudio-bridge: R/bridge.R
# Core HTTP server for LLM agent ↔ RStudio interaction
# Dependencies: httpuv, jsonlite

#' Start the RStudio Agent Bridge HTTP server
#'
#' Launches an httpuv server on localhost:8765 that allows LLM agents
#' to execute R code, inspect objects, and push data into the R environment.
#'
#' @param port Integer. Port to listen on (default: 8765L)
#' @param host Character. Host address to bind (default: "127.0.0.1")
#' @param history_file Character. Path to the audit trail file
#' @param quiet Logical. Suppress startup message if TRUE
#'
#' @return Invisibly returns the server object
#' @export
#'
#' @examples
#' \dontrun{
#'   start_bridge()
#' }
start_bridge <- function(port = 8765L, host = "127.0.0.1",
                         history_file = NULL, quiet = FALSE) {

  # Ensure dependencies
  for (pkg in c("httpuv", "jsonlite")) {
    if (!requireNamespace(pkg, quietly = TRUE)) {
      install.packages(pkg, quiet = TRUE)
    }
  }

  # Set up history file path
  if (is.null(history_file)) {
    history_file <- file.path(getwd(), "agent_code_history.R")
  }
  # Ensure the history file exists
  if (!file.exists(history_file)) {
    writeLines(c("# RStudio Agent Bridge — Code Audit Trail",
                 paste0("# Created: ", Sys.time()),
                 ""), history_file)
  }

  # ── Helper: append code to history file ──
  append_to_history <- function(code) {
    timestamp <- format(Sys.time(), "%Y-%m-%d %H:%M:%S")
    entry <- paste0("\n# [", timestamp, "]\n",
                    code, "\n")
    cat(entry, file = history_file, append = TRUE)
    invisible(NULL)
  }

  # ── Helper: send JSON response ──
  json_response <- function(body_data, status = 200L) {
    list(
      status = status,
      headers = list(
        "Content-Type" = "application/json",
        "Access-Control-Allow-Origin" = "*",
        "Access-Control-Allow-Headers" = "Content-Type"
      ),
      body = jsonlite::toJSON(body_data, auto_unbox = TRUE, force = TRUE)
    )
  }

  # ── Core app ──
  app <- list(call = function(req) {
    path <- req$PATH_INFO
    method <- req$REQUEST_METHOD

    # CORS preflight
    if (method == "OPTIONS") {
      return(list(
        status = 200L,
        headers = list(
          "Access-Control-Allow-Origin" = "*",
          "Access-Control-Allow-Headers" = "Content-Type"
        ),
        body = ""
      ))
    }

    # ── GET /ping ──
    if (path == "/ping") {
      return(list(
        status = 200L,
        headers = list("Content-Type" = "text/plain"),
        body = "pong"
      ))
    }

    # ── POST /eval ──
    if (path == "/eval" && method == "POST") {
      result <- tryCatch({
        body_raw <- req$rook.input$read(-1)
        body_text <- rawToChar(body_raw)
        parsed <- tryCatch(
          jsonlite::fromJSON(body_text),
          error = function(e) NULL
        )
        if (is.null(parsed) || is.null(parsed$code)) {
          return(json_response(
            list(success = FALSE, output = "Invalid JSON: missing 'code' field"),
            status = 400L
          ))
        }
        code <- parsed$code

        # Log to history
        append_to_history(code)

        # Execute in global environment
        out <- capture.output({
          value <- eval(parse(text = code), envir = .GlobalEnv)
        })

        list(success = TRUE, output = out)
      }, error = function(e) {
        list(success = FALSE, output = conditionMessage(e))
      })
      return(json_response(result))
    }

    # ── GET /objects ──
    if (path == "/objects") {
      objs <- ls(.GlobalEnv)
      info <- lapply(objs, function(n) {
        o <- get(n, envir = .GlobalEnv)
        entry <- list(name = n)
        if (inherits(o, "Seurat")) {
          entry$type <- "Seurat"
          entry$cells <- ncol(o)
          entry$features <- nrow(o)
        } else if (is.data.frame(o)) {
          entry$type <- "data.frame"
          entry$rows <- nrow(o)
          entry$cols <- ncol(o)
        } else if (is.matrix(o)) {
          entry$type <- "matrix"
          entry$rows <- nrow(o)
          entry$cols <- ncol(o)
        } else if (is.list(o)) {
          entry$type <- "list"
          entry$length <- length(o)
        } else if (is.function(o)) {
          entry$type <- "function"
        } else if (is.character(o)) {
          entry$type <- "character"
          entry$length <- length(o)
        } else {
          entry$type <- class(o)[1]
        }
        entry
      })
      return(json_response(info))
    }

    # ── GET /data/:name ──
    if (grepl("^/data/", path)) {
      obj_name <- sub("^/data/", "", path)
      if (!exists(obj_name, envir = .GlobalEnv)) {
        return(json_response(
          list(error = paste0("Object '", obj_name, "' not found")),
          status = 404L
        ))
      }
      obj <- get(obj_name, envir = .GlobalEnv)

      result <- tryCatch({
        if (is.data.frame(obj)) {
          # Return first 1000 rows as JSON
          n_show <- min(1000, nrow(obj))
          jsonlite::toJSON(list(
            name = obj_name,
            type = "data.frame",
            rows = nrow(obj),
            cols = ncol(obj),
            colnames = colnames(obj),
            data = obj[1:n_show, , drop = FALSE]
          ), force = TRUE)
        } else if (inherits(obj, "Seurat")) {
          # Return summary
          jsonlite::toJSON(list(
            name = obj_name,
            type = "Seurat",
            cells = ncol(obj),
            features = nrow(obj),
            assays = names(obj@assays),
            reductions = names(obj@reductions),
            meta_cols = colnames(obj[[]])
          ), auto_unbox = TRUE, force = TRUE)
        } else if (is.list(obj)) {
          jsonlite::toJSON(list(name = obj_name, type = "list",
                                 length = length(obj),
                                 names = names(obj)),
                           auto_unbox = TRUE, force = TRUE)
        } else if (is.vector(obj) && length(obj) <= 100) {
          jsonlite::toJSON(list(name = obj_name, type = class(obj)[1],
                                 length = length(obj), value = obj),
                           auto_unbox = TRUE, force = TRUE)
        } else {
          jsonlite::toJSON(list(name = obj_name, type = class(obj)[1],
                                 length = length(obj)),
                           auto_unbox = TRUE, force = TRUE)
        }
      }, error = function(e) {
        jsonlite::toJSON(list(error = conditionMessage(e)),
                         auto_unbox = TRUE)
      })

      return(list(
        status = 200L,
        headers = list(
          "Content-Type" = "application/json",
          "Access-Control-Allow-Origin" = "*"
        ),
        body = result
      ))
    }

    # ── POST /attach ──
    if (path == "/attach" && method == "POST") {
      result <- tryCatch({
        body_raw <- req$rook.input$read(-1)
        body_text <- rawToChar(body_raw)
        parsed <- jsonlite::fromJSON(body_text)
        if (is.null(parsed$name) || is.null(parsed$value)) {
          return(json_response(
            list(success = FALSE, output = "Need 'name' and 'value' fields"),
            status = 400L
          ))
        }
        assign(parsed$name, parsed$value, envir = .GlobalEnv)
        list(success = TRUE, output = paste0("Assigned '", parsed$name,
                                             "' to .GlobalEnv"))
      }, error = function(e) {
        list(success = FALSE, output = conditionMessage(e))
      })
      return(json_response(result))
    }

    # ── GET /history ──
    if (path == "/history") {
      if (!file.exists(history_file)) {
        return(json_response(list(history = "", entries = 0L)))
      }
      lines <- readLines(history_file, warn = FALSE)
      return(json_response(list(
        file = history_file,
        lines = length(lines),
        content = paste(lines, collapse = "\n")
      )))
    }

    # ── GET /code ── (alias for /history with raw content)
    if (path == "/code") {
      if (!file.exists(history_file)) {
        return(list(
          status = 200L,
          headers = list("Content-Type" = "text/plain"),
          body = "# No code history yet"
        ))
      }
      content <- paste(readLines(history_file, warn = FALSE), collapse = "\n")
      return(list(
        status = 200L,
        headers = list("Content-Type" = "text/plain"),
        body = content
      ))
    }

    # ── 404 ──
    list(
      status = 404L,
      headers = list("Content-Type" = "text/plain"),
      body = paste0("Not found: ", path)
    )
  })

  # ── Start server ──
  server <- httpuv::startServer(host, as.integer(port), app)

  if (!quiet) {
    message <- paste0(
      "\n┌", paste(rep("─", 42), collapse = ""), "┐\n",
      "  RStudio Agent Bridge active\n",
      "  http://", host, ":", port, "\n",
      "  \n",
      "  Agent code audit: ", history_file, "\n",
      "└", paste(rep("─", 42), collapse = ""), "┘\n"
    )
    packageStartupMessage(message)
  }

  invisible(server)
}

#' Stop the RStudio Agent Bridge
#'
#' @param server A server object returned by start_bridge()
#' @export
stop_bridge <- function(server) {
  if (!is.null(server)) {
    httpuv::stopServer(server)
    message("RStudio Agent Bridge stopped.")
  }
  invisible(NULL)
}
