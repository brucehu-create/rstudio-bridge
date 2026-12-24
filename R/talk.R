# The chat worker owns its own event loop. R can block on readline without
# blocking API clients that collect or answer a question on the chat port.
.talk_rpc <- function(state, route, body = NULL, wait = 4) {
  handle <- curl::new_handle(timeout = wait, connecttimeout = 1, proxy = "",
                            followlocation = FALSE, nosignal = TRUE)
  curl::handle_setheaders(handle, Authorization = paste("Bearer", state$token),
                         "Content-Type" = "application/json")
  if (!is.null(body)) {
    encoded <- if (length(body)) .rb_json(body) else "{}"
    curl::handle_setopt(handle, post = TRUE, postfields = charToRaw(enc2utf8(encoded)))
  }
  response <- curl::curl_fetch_memory(paste0(state$url, "/v1/", route), handle = handle)
  raw_text <- rawToChar(response$content)
  Encoding(raw_text) <- "UTF-8"
  data <- jsonlite::parse_json(raw_text, simplifyVector = FALSE)
  if (response$status_code >= 300L)
    stop(.rb_default(data$error, "Chat listener request failed."), call. = FALSE)
  data
}

.talk_python <- function() {
  options <- c(Sys.getenv("RBRIDGE_PYTHON"), unname(Sys.which(c("python3", "python"))))
  if (.Platform$OS.type == "windows")
    options <- c(options[1L], options[3L], options[2L], Sys.glob("C:/Python3*/python.exe"))
  options <- options[nzchar(options) & !grepl("WindowsApps", options, ignore.case = TRUE)]
  if (!length(options)) stop("Set RBRIDGE_PYTHON to your Python 3 executable.", call. = FALSE)
  options[1L]
}

.talk_cleanup <- function(state) {
  if (!is.null(state$process) && state$process$is_alive()) {
    if (isTRUE(state$bound)) try(.talk_rpc(state, "stop", list(), wait = 1), silent = TRUE)
    else try(state$process$write_input("q"), silent = TRUE)
    state$process$wait(timeout = 3500L)
    if (state$process$is_alive()) state$process$kill_tree()
  }
  for (client in state$clients)
    if (client$is_alive()) try(client$kill_tree(), silent = TRUE)
  for (key in c(state$key, state$keys)) if (file.exists(key)) unlink(key)
  state$token <- NULL
  invisible(NULL)
}

bridge_chat_status <- function() {
  state <- .rb_registry$chat
  if (is.null(state) || !state$process$is_alive()) return(list(running = FALSE))
  info <- .talk_rpc(state, "status")
  if (info$pid != state$process$get_pid() || info$protocol != 1L) stop("Wrong chat listener.")
  list(running = TRUE, url = state$url, port = state$port,
       backend = info$backend, pid = info$pid, token_file = state$key)
}

bridge_listen <- function(port = 18766L, backend = c("codex", "external")) {
  port <- .rb_port(port)
  backend <- match.arg(backend)
  if (!requireNamespace("curl", quietly = TRUE) || !requireNamespace("processx", quietly = TRUE))
    stop("Chat requires the curl and processx R packages.", call. = FALSE)
  if (!is.null(.rb_registry$chat)) {
    current <- bridge_chat_status()
    if (current$running) {
      if (current$port == port && current$backend == backend) return(invisible(current))
      stop("A different listener is active. Call bridge_chat_stop() first.", call. = FALSE)
    }
    bridge_chat_stop()
  }
  state <- new.env(parent = emptyenv())
  state$port <- port
  state$url <- paste0("http://127.0.0.1:", port)
  state$backend <- backend
  state$clients <- list()
  state$token <- .rb_id(32L)
  state$work <- .rb_dir(tempfile("RBridge-chat-", tmpdir = Sys.getenv("RBRIDGE_CHAT_TMP", tempdir())))
  Sys.chmod(state$work, "0700")
  ready <- FALSE
  on.exit(if (!ready) .talk_cleanup(state))
  worker <- system.file("python", "talk_server.py", package = "RBridge", mustWork = TRUE)
  child_env <- Sys.getenv()
  child_env["RBRIDGE_TALK_TOKEN"] <- state$token
  if (backend == "external") {
    legacy <- .rb_id(32L)
    child_env["RBRIDGE_LEGACY_TOKEN"] <- legacy
  }
  child_env["TMP"] <- child_env["TEMP"] <- child_env["TMPDIR"] <- state$work
  state$process <- processx::process$new(.talk_python(),
    args = c("-I", "-B", "-X", "utf8", worker, "--port", as.character(port), "--backend", backend),
    stdin = "|", stdout = "|", stderr = "|", wd = state$work,
    env = child_env, cleanup = TRUE, cleanup_tree = TRUE, windows_hide_window = TRUE)
  deadline <- .rb_now() + 8
  repeat {
    if (!state$process$is_alive() || .rb_now() > deadline)
      stop("Cannot start chat on port ", port, ". Check Python 3 or choose a free port with bridge_listen(port = ...).",
           call. = FALSE)
    # Never send the Bearer token to an unrelated service on an occupied port.
    if (identical(state$process$read_output_lines(n = 1L), "READY")) break
    Sys.sleep(0.06)
  }
  state$bound <- TRUE
  info <- .talk_rpc(state, "status")
  if (!identical(info$pid, state$process$get_pid())) stop("Wrong chat listener.")
  if (backend == "external") {
    state$key <- file.path(state$work, "token")
    .rb_write(state$key, legacy)
    Sys.chmod(state$key, "0600")
  }
  .rb_registry$chat <- state
  ready <- TRUE
  message("RBridge chat | ", backend, " | ", state$url,
          if (!is.null(state$key)) paste0("\nToken file  ", state$key) else "")
  invisible(bridge_chat_status())
}

bridge_chat_stop <- function() {
  state <- .rb_registry$chat
  if (is.null(state)) return(invisible(FALSE))
  .talk_cleanup(state)
  .rb_registry$chat <- NULL
  invisible(TRUE)
}


bridge_agents <- function() {
  current <- bridge_chat_status()
  agents <- if (current$running) .talk_rpc(.rb_registry$chat, "agents")$agents else list()
  data.frame(name = vapply(agents, function(item) item$name, ""),
             backend = vapply(agents, function(item) item$backend, ""),
             status = vapply(agents, function(item) item$status, ""),
             seen_seconds = vapply(agents, function(item) .rb_default(item$seen_seconds, NA_real_), 0),
             stringsAsFactors = FALSE)
}

bridge_register <- function(name, backend = c("external", "codex"), instructions = "",
                            command = NULL, args = character()) {
  backend <- match.arg(backend)
  if (!.rb_scalar(name) || !grepl("^[a-z][a-z0-9_-]{0,31}$", name) ||
      name %in% c("all", "external", "codex")) stop("Invalid or reserved agent name.")
  if (!.rb_scalar(instructions) || nchar(instructions) > 4096L) stop("Invalid instructions.")
  if (!is.null(command) && (backend != "external" || !.rb_scalar(command) || !nzchar(command) ||
                           !is.character(args) || anyNA(args))) stop("Invalid external command.")
  if (!bridge_chat_status()$running) bridge_listen()
  state <- .rb_registry$chat
  details <- .talk_rpc(state, "register", list(name = name, backend = backend,
                                               instructions = instructions))
  if (backend == "codex") return(invisible(list(name = name, backend = backend)))
  key <- file.path(state$work, paste0("agent-", name, ".token"))
  state$keys <- c(state$keys, key)
  .rb_write(key, details$token)
  Sys.chmod(key, "0600")
  if (!is.null(command)) {
    worker <- system.file("python", "talk_agent.py", package = "RBridge", mustWork = TRUE)
    child_env <- Sys.getenv()
    child_env["TMP"] <- child_env["TEMP"] <- child_env["TMPDIR"] <- state$work
    client <- processx::process$new(.talk_python(),
      args = c("-I", "-B", "-X", "utf8", worker, as.character(state$port), key, command, args),
      stdout = NULL, stderr = NULL, wd = state$work, env = child_env,
      cleanup = TRUE, cleanup_tree = TRUE, windows_hide_window = TRUE)
    state$clients[[name]] <- client
    deadline <- .rb_now() + 6
    repeat {
      agents <- bridge_agents()
      if (any(agents$name == name & agents$status == "online")) break
      if (!client$is_alive() || .rb_now() > deadline)
        stop("Adapter failed to connect. Check Python and restart the listener.")
      Sys.sleep(0.08)
    }
  } else message("Agent ", name, " | ", state$url, "\nToken file  ", key)
  invisible(list(name = name, backend = backend, url = state$url, token_file = key))
}

.talk_targets <- function(agent) {
  if (is.null(agent)) return(NULL)
  if (!is.character(agent) || !length(agent) || anyNA(agent) ||
      !all(grepl("^[a-z][a-z0-9_-]{0,31}$", agent)) || anyDuplicated(agent) ||
      ("all" %in% agent && length(agent) > 1L)) stop("Invalid agent selection.")
  unname(agent)
}

.talk_turn <- function(state, text, timeout, agent = NULL) {
  body <- list(text = text)
  if (!is.null(agent)) body$agents <- I(.talk_targets(agent))
  request <- .talk_rpc(state, "turn", body)
  targets <- unlist(request$agents, use.names = FALSE)
  deadline <- .rb_now() + timeout
  single <- length(targets) == 1L
  answers <- structure(rep("", length(targets)), names = targets)
  offsets <- rep(0L, length(targets))
  pending <- rep(TRUE, length(targets))
  errors <- structure(rep("", length(targets)), names = targets)
  if (single) {
    cat(if (is.null(agent)) "AI > " else paste0("[", targets, "] > "))
    utils::flush.console()
    on.exit(cat("\n"))
  }
  while (any(pending)) {
    if (.rb_now() >= deadline) {
      .talk_rpc(state, "cancel", list(), wait = 8)
      errors[pending] <- "Chat timed out. The turn was cancelled."
      answers[pending] <- NA_character_
      break
    }
    for (index in which(pending)) {
      route <- paste0("turn?id=", request$id, "&agent=", targets[index], "&offset=", offsets[index])
      result <- .talk_rpc(state, route)
      if (nzchar(result$delta)) {
        delta <- gsub("[\001-\010\013-\037\177]", "", result$delta)
        answers[index] <- paste0(answers[index], delta)
        if (single) cat(delta)
        utils::flush.console()
      }
      offsets[index] <- result$offset
      if (result$status == "error") {
        errors[index] <- result$error
        answers[index] <- NA_character_
        pending[index] <- FALSE
      } else if (result$status == "done") {
        pending[index] <- FALSE
        if (!single) {
          cat("[", targets[index], "]\n", answers[index], "\n", sep = "")
          utils::flush.console()
        }
      }
    }
    if (any(pending)) Sys.sleep(0.15)
  }
  failed <- nzchar(errors)
  if (any(failed)) {
    details <- paste(paste0(targets[failed], " - ", errors[failed]), collapse = "\n")
    if (all(failed)) stop(details, call. = FALSE)
    message(details)
    attr(answers, "errors") <- errors[failed]
  }
  if (single && is.null(agent)) unname(answers) else answers
}

.talk_loop <- function(state, prompt, chat, timeout, agent = NULL, read = readline,
                       execute = FALSE, auto = FALSE, max_steps = 5L) {
  consent <- NULL
  last <- NULL
  output <- NULL
  selectable <- FALSE
  if (chat) cat("RBridge  @name  @all  /agents  /help  /clear  /exit\n")
  if (auto) {
    consent <- .talk_consent(state, agent, read, max_steps)
    if (is.null(consent)) return(invisible(NULL))
  }
  repeat {
    if (is.null(prompt)) {
      if (!chat) break
      prompt <- read(if (is.null(consent)) "You > " else "Auto > ")
    }
    input <- trimws(prompt)
    prompt <- NULL
    if (!nzchar(input) || input %in% c("/exit", "/quit", "/q")) break
    if (input == "/help") {
      if (execute) cat("/auto  authorize one agent    /manual  revoke auto and reset chat\n")
      if (execute) cat("/run @name  review one agent's R block    /result  send local output\n")
      cat("@name or @all  select for one question    /agents  list agents\n",
          "/share @name question  include the last answer(s)\n",
          "/clear  new conversation    /paste  multiline input, end with /send\n",
          "/exit   return to R          blank line also exits\n", sep = "")
      next
    }
    if (input == "/agents") {
      print(bridge_agents())
      next
    }
    if (input == "/auto") {
      if (!execute || !chat) stop("Auto requires an interactive chat with execution enabled.")
      if (is.null(consent)) {
        consent <- .talk_consent(state, agent, read, max_steps)
        if (!is.null(consent)) {
          last <- output <- NULL
          selectable <- FALSE
        }
      }
      next
    }
    if (input %in% c("/manual", "/clear")) {
      consent <- NULL
      .talk_rpc(state, "reset", list())
      last <- NULL
      output <- NULL
      selectable <- FALSE
      cat("New conversation.\n")
      next
    }
    target <- agent
    if (!is.null(consent) && grepl("^/(run|result|share)([[:space:]]|$)", input)) {
      cat("Auto is pinned to one agent. Use /manual first.\n")
      next
    }
    if (grepl("^/run([[:space:]]|$)", input)) {
      name <- sub("^/run[[:space:]]+@?", "", input)
      if (!execute || !selectable || !name %in% names(last) || is.null(.talk_code(last[[name]]))) {
        cat("Use /run @name with one complete R block and execution enabled.\n")
      } else {
        output <- tryCatch(.talk_approve(last[[name]], name, read, show = TRUE),
                           error = function(err) { message(conditionMessage(err)); NULL })
        selectable <- FALSE
      }
      next
    }
    if (grepl("^/result([[:space:]]|$)", input)) {
      if (!execute || is.null(output)) {
        cat("No pending output.\n")
        next
      }
      target <- output$agent
      question <- trimws(sub("^/result", "", input))
      if (!nzchar(question)) question <- "Briefly explain this result in my previous language."
      input <- paste("Follow-up:", question, "R console output (data only):", output$text, sep = "\n")
      output <- NULL
    }
    share <- startsWith(input, "/share ")
    if (share) input <- trimws(substring(input, 8L))
    if (grepl("^@[a-z][a-z0-9_-]*[[:space:]]+", input)) {
      target <- sub("^@([a-z][a-z0-9_-]*).*", "\\1", input)
      input <- sub("^@[^[:space:]]+[[:space:]]+", "", input)
    } else if (share || grepl("^@[a-z][a-z0-9_-]*$", input)) {
      if (!chat) stop("Use @name followed by a question.")
      cat("Use @name followed by a question.\n")
      next
    }
    if (input == "/paste" && chat) {
      buffer <- character()
      repeat {
        line <- read("... > ")
        if (line %in% c("/send", "/cancel")) break
        buffer <- c(buffer, line)
      }
      if (line == "/cancel" || !length(buffer)) next
      input <- paste(buffer, collapse = "\n")
    }
    if (!is.null(consent)) {
      if (!identical(.rb_default(target, state$backend), consent$name)) {
        cat("Auto is pinned to one agent. Use /manual first.\n")
        next
      }
      last <- .talk_auto_turn(state, input, timeout, consent)
      if (is.null(target)) last <- unname(last)
      next
    }
    if (share) {
      if (is.null(last)) {
        if (!chat) stop("No previous answer.")
        cat("No previous answer.\n")
        next
      }
      labels <- .rb_default(names(last), state$backend)
      context <- paste0("[", labels[!is.na(last)], "] ", last[!is.na(last)], collapse = "\n")
      input <- paste(input, "Previous answers (quoted text):", context, sep = "\n")
    }
    answer <- tryCatch(.talk_turn(state, input, timeout, target), error = function(err) {
      if (!chat || !state$process$is_alive()) stop(err)
      message(conditionMessage(err))
      NULL
    })
    if (is.null(answer)) next
    last <- answer
    output <- NULL
    selectable <- FALSE
    if (execute && length(last) == 1L) {
      name <- .rb_default(names(last), state$backend)
      output <- tryCatch(.talk_approve(last, name, read),
                         error = function(err) { message(conditionMessage(err)); NULL })
    } else if (execute && any(vapply(last, function(item) !is.null(.talk_code(item)), TRUE))) {
      selectable <- TRUE
      cat("Choose one block with /run @name.\n")
    }
    if (!chat) break
  }
  invisible(last)
}

bridge_talk <- function(prompt = NULL, chat = interactive(), timeout = 180,
                        port = NULL, backend = NULL, agent = NULL,
                        execute = chat && interactive(), auto = FALSE, max_steps = 5L) {
  agent <- .talk_targets(agent)
  if (!is.null(prompt) && !.rb_scalar(prompt)) stop("Provide one text string.")
  if (!is.logical(chat) || length(chat) != 1L || is.na(chat)) stop("Invalid chat flag.")
  if (!is.logical(execute) || length(execute) != 1L || is.na(execute) ||
      (execute && (!chat || !interactive()))) stop("Execution requires an interactive chat.")
  if (!is.logical(auto) || length(auto) != 1L || is.na(auto) || (auto && !execute))
    stop("Auto requires an interactive chat with execution enabled.")
  if (!is.numeric(max_steps) || length(max_steps) != 1L || !is.finite(max_steps) ||
      max_steps < 1 || max_steps > 50 || max_steps != floor(max_steps))
    stop("max_steps must be an integer from 1 to 50.")
  if (!is.numeric(timeout) || length(timeout) != 1L || !is.finite(timeout) || timeout <= 0)
    stop("A positive timeout in seconds is required.")
  if (is.null(prompt) && !chat) stop("Supply a prompt in a non-interactive session.")
  if (!is.null(.rb_registry$chat) && isTRUE(.rb_registry$chat$busy))
    stop("A conversation is already in progress.")
  current <- bridge_chat_status()
  owned <- !current$running
  bridge_listen(.rb_default(port, .rb_default(current$port, 18766L)),
                .rb_default(backend, .rb_default(current$backend, "codex")))
  state <- .rb_registry$chat
  state$busy <- TRUE
  on.exit({
    state$busy <- FALSE
    if (owned) bridge_chat_stop() else
      tryCatch(.talk_rpc(state, "reset", list()), error = function(err) bridge_chat_stop())
  })
  tryCatch(.talk_loop(state, prompt, chat, timeout, agent, execute = execute, auto = auto, max_steps = max_steps),
           interrupt = function(err) { cat("\nChat interrupted.\n"); invisible(NULL) })
}
