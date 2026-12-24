library(RBridge)
local({
  consent <- getFromNamespace(".talk_consent", "RBridge")
  auto_turn <- getFromNamespace(".talk_auto_turn", "RBridge")
  registry <- getFromNamespace(".rb_registry", "RBridge")
  state <- new.env()
  state$backend <- "codex"
  registry$chat <- state
  on.exit({registry$chat <- NULL; rm(list = "auto_scores", envir = .GlobalEnv)})
  fails <- function(expr) inherits(try(expr, silent = TRUE), "try-error")
  allow <- function(prompt) "AUTO"
  stopifnot(fails(bridge_talk("test", chat = FALSE, auto = TRUE)),
            fails(bridge_talk("test", max_steps = 0)),
            fails(bridge_talk("test", max_steps = 1.2)),
            fails(bridge_talk("test", max_steps = 51)),
            fails(consent(state, "all", allow, 2L)),
            fails(consent(state, "external", allow, 2L)),
            fails(consent(state, c("one", "two"), allow, 2L)),
            is.null(consent(state, NULL, function(prompt) "y", 2L)))
  grant <- consent(state, NULL, allow, 3L)
  assign("auto_scores", c(4L,6L), envir = .GlobalEnv)
  fence <- function(code) paste("\x60\x60\x60r", code, "\x60\x60\x60", sep = "\n")
  requests <- character()
  simulate <- function(replies, who = "codex") {
    requests <<- character()
    auto_turn(state, "inspect", 10, grant, function(state, text, timeout, agent) {
      stopifnot(agent == grant$name)
      requests <<- c(requests, text)
      stats::setNames(replies[[length(requests)]], who)
    })
  }
  answer <- simulate(c(fence("print(sum(auto_scores))"), fence("stop('expected')"),
                       fence("auto_scores <- auto_scores * 2L\nprint(sum(auto_scores))"),
                       fence("auto_scores <- NULL")))
  stopifnot(length(requests) == 4L, grepl("auto_scores", requests[1L]),
            grepl("10", requests[2L]), grepl("R failed", requests[3L]),
            grepl("expected", requests[3L]), grepl("20", requests[4L]),
            grepl("Limit reached", requests[4L]), sum(auto_scores) == 20L)
  duplicate <- fence("auto_scores <- auto_scores + 1L")
  simulate(c(duplicate, duplicate))
  stopifnot(sum(auto_scores) == 22L, length(requests) == 2L,
            fails(simulate(duplicate, "other")), sum(auto_scores) == 22L)
  simulate(c(fence("cat(strrep('a', 3200L))"), "finished"))
  stopifnot(grepl("truncated", requests[2L]), nchar(requests[2L]) < 3200L)
  registry$chat <- NULL
  stopifnot(fails(simulate(duplicate)))
})
