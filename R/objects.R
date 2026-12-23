.rb_names <- function() ls(envir = .GlobalEnv, all.names = FALSE, sorted = FALSE)

.rb_object <- function(name) {
  .rb_text(name, "object name", max_bytes = 1024L)
  if (!exists(name, envir = .GlobalEnv, inherits = FALSE))
    .rb_fail(404, paste("Object not found:", name))
  if (bindingIsActive(name, .GlobalEnv)) .rb_fail(409, "Active binding requires explicit evaluation")
  get(name, envir = .GlobalEnv, inherits = FALSE)
}

.rb_description <- function(state, name) {
  if (exists(name, state$descriptions, inherits = FALSE))
    state$descriptions[[name]] else NULL
}

.rb_metadata <- function(state, name, object, detail = FALSE) {
  info <- list(name = name, type = class(object)[1L])
  info$description <- .rb_description(state, name)
  if (inherits(object, "Seurat")) {
    # Only inspect metadata and layer names. Do not convert an assay to a dense matrix.
    if (!requireNamespace("SeuratObject", quietly = TRUE))
      return(c(info, list(note = "Install SeuratObject to inspect this object.")))
    info$cells <- ncol(object)
    info$features <- nrow(object)
    if (detail) {
      assays <- methods::slot(object, "assays")
      info$assays <- I(.rb_default(names(assays), character()))
      info$reductions <- I(.rb_default(names(methods::slot(object, "reductions")), character()))
      info$meta_cols <- I(colnames(methods::slot(object, "meta.data")))
      info$layers <- lapply(assays, function(assay) {
        if ("layers" %in% methods::slotNames(assay))
          I(names(methods::slot(assay, "layers"))) else
          I(intersect(c("counts", "data", "scale.data"), methods::slotNames(assay)))
      })
    }
  } else if (is.data.frame(object) || is.matrix(object) || inherits(object, "Matrix")) {
    info$rows <- nrow(object)
    info$cols <- ncol(object)
  } else if (!is.function(object) && !is.environment(object)) {
    info$length <- length(object)
  }
  if (detail) info$bytes <- as.numeric(utils::object.size(object))
  info
}

.rb_objects <- function(state) {
  lapply(sort(.rb_names()), function(name) {
    tryCatch(.rb_metadata(state, name, .rb_object(name)), error = function(err)
      list(name = name, type = "unavailable", error = conditionMessage(err)))
  })
}

.rb_preview <- function(state, name, params) {
  object <- .rb_object(name)
  info <- .rb_metadata(state, name, object, TRUE)
  if (is.data.frame(object) || is.matrix(object)) {
    offset <- .rb_int(.rb_default(params$offset, 0L), "offset", 0, .Machine$integer.max)
    limit <- .rb_int(.rb_default(params$limit, 1000L), "limit", 1L, 1000L)
    fields <- colnames(object)
    if (is.null(fields)) fields <- sprintf("V%d", seq_len(ncol(object)))
    chosen <- .rb_default(params$column, fields)
    if (anyDuplicated(fields) || anyDuplicated(chosen) || any(!chosen %in% fields))
      .rb_fail(400, "Missing or duplicate columns")
    if (length(chosen) > 256L) .rb_fail(413, "Select at most 256 columns")
    count <- max(0L, min(limit, nrow(object) - offset))
    rows <- offset + seq_len(count)
    subset <- if (inherits(object, "data.table"))
      object[rows, match(chosen, fields), with = FALSE] else
      object[rows, match(chosen, fields), drop = FALSE]
    if (!is.data.frame(subset)) subset <- as.data.frame(subset, optional = TRUE)
    names(subset) <- chosen
    info$colnames <- I(chosen)
    info$rownames <- I(if (is.matrix(object) && is.null(rownames(object)))
      as.character(rows) else rownames(subset))
    rownames(subset) <- NULL
    info$offset <- offset
    info$returned <- count
    info$truncated <- offset > 0L || count < nrow(object) || length(chosen) < ncol(object)
    info$data <- subset
  } else if (is.list(object) && !inherits(object, "Seurat")) {
    info$names <- I(utils::head(.rb_default(names(object), character()), 1000L))
  } else if (!is.null(object) && is.atomic(object) && is.null(dim(object)) && length(object) <= 100L) {
    info$value <- I(object)
  }
  body <- .rb_json(info)
  if (nchar(body, type = "bytes") > 8L * 1024L * 1024L)
    .rb_fail(413, "Preview exceeds 8 MiB. Request fewer rows or columns.")
  .rb_response(body)
}

.rb_guide <- function(state) {
  escape <- function(value) {
    text <- gsub("[\r\n]+", " ", .rb_default(value, ""))
    gsub("|", "\\|", text, fixed = TRUE)
  }
  entries <- vapply(.rb_objects(state), function(info) {
    size <- if (!is.null(info$cells)) paste(info$cells, "x", info$features) else
      if (!is.null(info$rows)) paste(info$rows, "x", info$cols) else
        as.character(.rb_default(info$length, "-"))
    sprintf("| %s | %s | %s | %s |", escape(info$name), escape(info$type), size,
            escape(info$description))
  }, character(1))
  content <- paste(c("# RBridge workspace", .rb_time(), "",
                     "| Object | Class | Dimensions or length | Description |",
                     "|---|---|---|---|", entries, ""), collapse = "\n")
  .rb_write(state$guide, content)
  content
}

.rb_assign <- function(state, payload, annotate = FALSE) {
  name <- .rb_text(payload[["name"]], "name", max_bytes = 512L)
  description <- payload[["description"]]
  if (!is.null(description) || annotate)
    description <- .rb_text(description, "description", allow_empty = TRUE, max_bytes = 8192L)
  present <- exists(name, .GlobalEnv, inherits = FALSE)
  if (annotate) {
    if (!present) .rb_fail(404, "Unknown global object")
  } else {
    if (present && !isTRUE(payload[["overwrite"]]))
      .rb_fail(409, "Object exists. Set overwrite=true to replace it.")
    if (present && (bindingIsActive(name, .GlobalEnv) || bindingIsLocked(name, .GlobalEnv)))
      .rb_fail(409, "Cannot replace active or locked binding")
    if (!"value" %in% names(payload)) .rb_fail(400, "Missing value")
    assign(name, payload[["value"]], .GlobalEnv)
  }
  if (is.null(description)) {
    if (exists(name, state$descriptions, inherits = FALSE))
      rm(list = name, envir = state$descriptions)
  } else {
    state$descriptions[[name]] <- description
  }
  list(success = TRUE, name = name, output = I(if (annotate) "Annotated" else "Assigned"),
       replaced = !annotate && present)
}
