.rb_version <- "2.1.0"
.rb_registry <- new.env(parent = emptyenv())
.rb_limit <- 2L * 1024L * 1024L
.rb_time <- function() format(Sys.time(), "%Y-%m-%dT%H:%M:%OS3Z", tz = "UTC")
.rb_id <- function(bytes = 16L) paste(as.character(openssl::rand_bytes(bytes)), collapse = "")
.rb_path <- function(path) normalizePath(path, winslash = "/", mustWork = TRUE)
.rb_scalar <- function(value) is.character(value) && length(value) == 1L && !is.na(value)
.rb_blank <- function(value) is.null(value) || identical(value, "")
.rb_default <- function(value, fallback) if (is.null(value)) fallback else value
.rb_now <- function() unname(proc.time()[["elapsed"]])

.rb_platform <- function() {
  # A stripped Windows process environment can leave cli's unload hook without an architecture.
  if (.Platform$OS.type == "windows" && !nzchar(Sys.getenv("PROCESSOR_ARCHITECTURE"))) {
    arch <- R.version$arch
    if (arch %in% c("x86_64", "aarch64"))
      Sys.setenv(PROCESSOR_ARCHITECTURE = if (arch == "x86_64") "AMD64" else "ARM64")
  }
}

.rb_fail <- function(status, message) {
  stop(structure(list(message = message, call = NULL, status = as.integer(status)),
                 class = c("rbridge_error", "error", "condition")))
}

.rb_text <- function(value, field, allow_empty = FALSE, max_bytes = .rb_limit) {
  if (!.rb_scalar(value) || (!allow_empty && !nzchar(trimws(value))) ||
      nchar(value, type = "bytes") > max_bytes)
    .rb_fail(400, paste("Invalid", field))
  enc2utf8(value)
}

.rb_int <- function(value, name, minimum, maximum) {
  if (length(value) != 1L || !(is.character(value) || is.numeric(value)) ||
      is.na(value) || !grepl("^[0-9]+$", as.character(value)) ||
      as.numeric(value) < minimum || as.numeric(value) > maximum)
    .rb_fail(400, paste("Invalid", name))
  as.integer(value)
}

.rb_json <- function(value) {
  as.character(jsonlite::toJSON(value, auto_unbox = TRUE, digits = I(17),
                                null = "null", na = "null", dataframe = "rows"))
}

.rb_response <- function(body, type = "application/json; charset=utf-8", status = 200L) {
  list(status = as.integer(status),
       headers = list("Content-Type" = type, "Cache-Control" = "no-store",
                      "X-Content-Type-Options" = "nosniff"),
       body = if (is.raw(body)) body else enc2utf8(body))
}

.rb_reply <- function(value, status = 200L) .rb_response(.rb_json(value), status = status)
.rb_plain <- function(text) .rb_response(text, "text/plain; charset=utf-8")
.rb_error <- function(message, status, request_id = NULL) {
  .rb_reply(list(success = FALSE, error = message, request_id = request_id,
                 output = I(character())), status)
}

.rb_read_body <- function(req) {
  content_type <- .rb_default(req$CONTENT_TYPE, req$HTTP_CONTENT_TYPE)
  if (!.rb_scalar(content_type) || !grepl("^application/json([[:space:]]*;|$)",
                                           content_type, ignore.case = TRUE))
    .rb_fail(415, "Expected application/json")
  bytes <- req$rook.input$read(.rb_limit + 1L)
  if (length(bytes) > .rb_limit) .rb_fail(413, "Body exceeds 2 MiB")
  body <- tryCatch(rawToChar(bytes), error = function(err) "")
  Encoding(body) <- "UTF-8"
  if (!validUTF8(body) || !startsWith(trimws(body), "{") || !jsonlite::validate(body))
    .rb_fail(400, "Invalid JSON object")
  payload <- jsonlite::parse_json(body, simplifyVector = FALSE)
  if (anyDuplicated(names(payload))) .rb_fail(400, "Duplicate field")
  if ("value" %in% names(payload))
    payload["value"] <- list(jsonlite::parse_json(body, simplifyVector = TRUE)[["value"]])
  payload
}

.rb_query <- function(query) {
  output <- list()
  if (.rb_blank(query)) return(output)
  decode <- function(text) httpuv::decodeURIComponent(gsub("+", " ", text, fixed = TRUE))
  query <- sub("^\\?", "", query)
  for (part in strsplit(query, "&", fixed = TRUE)[[1L]]) {
    key <- decode(sub("=.*$", "", part))
    if (!key %in% c("offset", "limit", "column"))
      .rb_fail(400, "Unknown query parameter")
    output[[key]] <- c(output[[key]], decode(sub("^[^=]*=?", "", part)))
  }
  output
}

.rb_dir <- function(path) {
  if (!dir.exists(path) && !dir.create(path, recursive = TRUE, mode = "0700", showWarnings = FALSE))
    stop("Cannot create directory: ", path)
  .rb_path(path)
}

.rb_read <- function(path, limit = 1048576L) {
  if (!file.exists(path)) return("")
  size <- file.size(path)
  stream <- file(path, "rb")
  on.exit(close(stream))
  if (size > limit) seek(stream, where = size - limit)
  value <- rawToChar(readBin(stream, "raw", n = min(size, limit)))
  if (size > limit) value <- sub("^[^\n]*\n?", "", value, useBytes = TRUE)
  Encoding(value) <- "UTF-8"
  if (!validUTF8(value)) value <- iconv(value, from = "UTF-8", to = "UTF-8", sub = "?")
  if (size > limit) paste0("[...truncated...]\n", value) else value
}

.rb_write <- function(path, value, append = FALSE) {
  stream <- file(path, if (append) "ab" else "wb")
  on.exit(close(stream))
  writeBin(charToRaw(enc2utf8(paste0(value, collapse = ""))), stream)
  invisible(path)
}

.rb_audit <- function(state, entry) {
  .rb_write(state$audit, paste0(.rb_json(c(list(time = .rb_time(), session_id = state$id),
                                         entry)), "\n"), append = TRUE)
}

.rb_session <- function(state) {
  list(version = .rb_version, mode = state$mode, session_id = state$id,
       project = state$project, cwd = .rb_path(getwd()), pid = Sys.getpid(),
       r_version = as.character(getRversion()), port = state$port,
       started = state$started, revision = state$revision, active = state$active,
       session_dir = state$folder, has_jobs = state$has_jobs,
       features = I(c("eval", "objects", "data", "guide", "history", "plots",
                      "requests", if (state$has_jobs) "jobs")))
}
