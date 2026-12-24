library(RBridge)
local({
  fence <- function(code) paste("\x60\x60\x60r", code, "\x60\x60\x60", sep = "\n")
  extract <- getFromNamespace(".talk_code", "RBridge")
  approve <- getFromNamespace(".talk_approve", "RBridge")
  code <- "chat_scores <- c(3, NA, 7)\nprint(mean(chat_scores, na.rm = TRUE))"
  block <- fence(code)
  stopifnot(identical(extract(block), code), is.null(extract("1 + 2")),
            is.null(extract(paste(block, block, sep="\n"))),
            is.null(extract(fence(paste0("1 #", "\u202e")))),
            is.null(extract(sub("r\n", "python\n", block))),
            is.null(extract(fence(strrep(" ", 9000L)))))
  denied <- approve(block, "review", function(prompt) "")
  stopifnot(is.null(denied), !exists("chat_scores", .GlobalEnv, inherits = FALSE))
  stopifnot(inherits(try(bridge_talk("test",chat=FALSE,execute=TRUE),silent=TRUE),"try-error"))
  check <- approve(fence("print(12L)"), "review", function(prompt) "y")
  stopifnot(check$text == "[1] 12", !bridge_status()$running)
  folder <- tempfile("chat-tests")
  dir.create(folder)
  start_bridge(httpuv::randomPort(), project=folder, open_source=FALSE, quiet=TRUE)
  on.exit(stop_bridge())
  before <- bridge_status()
  output <- approve(block, "review", function(prompt) "yes")
  stopifnot(output$agent == "review", output$text == "[1] 5",
            identical(get("chat_scores",.GlobalEnv), c(3,NA,7)),
            bridge_status()$revision == before$revision + 1L)
  failed <- approve(fence("stop('expected')"), "review", function(prompt) "y")
  stopifnot(grepl("expected",failed$text), is.null(bridge_status()$active))
  rm(list = "chat_scores", envir=.GlobalEnv)
})
