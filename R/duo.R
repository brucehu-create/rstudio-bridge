# Each helper call owns its listener. Leave existing registrations untouched.
.rb_claude_cli <- function() {
  path <- Sys.getenv("RBRIDGE_CLAUDE", "")
  if (!nzchar(path)) path <- unname(Sys.which(if (.Platform$OS.type == "windows") "claude.exe" else "claude"))
  if (!nzchar(path) && .Platform$OS.type == "windows" && nzchar(Sys.getenv("LOCALAPPDATA"))) {
    paths <- Sys.glob(file.path(Sys.getenv("LOCALAPPDATA"), "Claude-3p",
                                 "claude-code", "*", "*", "claude.exe"))
    if (length(paths)) path <- paths[which.max(file.mtime(paths))]
  }
  if (!nzchar(path) || !file.exists(path) || dir.exists(path))
    stop("Set RBRIDGE_CLAUDE to a Claude Code executable.", call. = FALSE)
  normalizePath(path, winslash = "/", mustWork = TRUE)
}

bridge_duo <- function(prompt = NULL, second = c("review", "claude"),
                       chat = interactive(), timeout = 180, port = 18766L,
                       execute = chat && interactive()) {
  second <- match.arg(second)
  if (bridge_chat_status()$running)
    stop("A listener is active. Use bridge_talk() with registered agents or stop it first.")
  if (second == "claude") command <- .rb_claude_cli()
  bridge_listen(port = port)
  on.exit(bridge_chat_stop())
  if (second == "review") {
    bridge_register("review", backend = "codex",
                    instructions = "Review the request independently and check assumptions.")
  } else {
    bridge_register("claude", command = command,
                    args = c("-p", "--tools", "", "--strict-mcp-config", "--disable-slash-commands",
                             "--no-session-persistence", "--output-format", "text"))
  }
  bridge_talk(prompt, agent = c("codex", second), chat = chat, timeout = timeout,
              execute = execute)
}
