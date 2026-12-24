# Only a complete, unambiguous R fence is eligible. Never treat inline code,
# prose, partial streams or non-R languages as execution requests.
.talk_code <- function(answer) {
  if (!.rb_scalar(answer)) return(NULL)
  lines <- strsplit(answer, "\n", fixed = TRUE)[[1L]]
  fences <- grep("^\\s*\x60\x60\x60", lines, perl = TRUE)
  if (length(fences) != 2L || diff(fences) < 2L ||
      !tolower(trimws(lines[fences[1L]])) %in% c("\x60\x60\x60r", "\x60\x60\x60 r") ||
      trimws(lines[fences[2L]]) != "\x60\x60\x60") return(NULL)
  code <- paste(lines[seq.int(fences[1L] + 1L, fences[2L] - 1L)], collapse = "\n")
  if (!nzchar(trimws(code)) || nchar(code, type = "bytes") > 8192L ||
      any(utf8ToInt(enc2utf8(code)) %in% c(8203:8207, 8234:8238, 8294:8297))) return(NULL)
  code
}

.talk_approve <- function(answer, agent, read = readline, show = FALSE) {
  code <- .talk_code(answer)
  if (is.null(code)) return(NULL)
  if (show) cat("[", agent, "]\n", code, "\n", sep = "")
  workspace <- .rb_registry$current
  if (!is.null(workspace) && (!is.null(workspace$active) || workspace$shutdown))
    stop("Workspace busy. Nothing executed.")
  approval <- read(paste0("Run in current R session (", agent, ")? [y/N] "))
  if (!tolower(trimws(approval)) %in% c("y", "yes")) {
    cat("Skipped.\n")
    return(NULL)
  }
  result <- .talk_execute(code, agent, workspace)
  cat("Local output. /result sends it to ", agent, ".\n", sep = "")
  result
}

.talk_execute <- function(code, agent, workspace) {
  if (!identical(workspace, .rb_registry$current)) stop("Workspace changed. Nothing executed.")
  if (is.null(workspace)) {
    result <- .rb_capture(code)
  } else {
    action <- .rb_transaction(workspace, "/eval", list(code = code), .rb_id(), paste0("chat.", agent))
    result <- action$value
  }
  lines <- c(as.character(result$output), as.character(result$messages),
             if (length(result$warnings)) paste("Warning:", result$warnings),
             if (!isTRUE(result$success)) paste("Error:", result$error))
  if (!length(lines)) lines <- "Done (no printed output)."
  preview <- paste(lines, collapse = "\n")
  preview <- gsub("[\001-\010\013-\037\177]", "", preview)
  if (nchar(preview) > 3000L || isTRUE(result$output_truncated))
    preview <- paste0(substr(preview, 1L, 3000L), "\n[truncated]")
  cat(preview, "\n", sep = "")
  if (identical(result$error, "Interrupted")) stop("R execution interrupted.")
  list(agent = agent, text = preview, success = isTRUE(result$success))
}
