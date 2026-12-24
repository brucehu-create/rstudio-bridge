# RBridge 2.2

**Chat with an AI in the R console, or connect a trusted local client to a running R session.** These features run independently. Loading the package opens no ports.

[中文使用指南](inst/QUICKSTART.zh.md) · [Release notes](NEWS.md) · [Agent protocol](AGENTS.md) · [MIT license](LICENSE.md)

## Install

Use R 4.2 or newer. From a fresh R session, install the tagged release and the optional console dependencies.

```r
install.packages(c("remotes", "curl", "processx"))
remotes::install_github("brucehu-create/rstudio-bridge@v2.2.0", upgrade = "never")
library(RBridge)
```

**Upgrading from the original scripts?** Stop the old service on port 8765 and check any startup files that source it. Back up those files before editing. V2 uses the package name `RBridge`, authenticated endpoints and new ports. Install the whole package instead of sourcing individual files. See [migration notes](NEWS.md).

## In the R console

Chat needs Python 3 and a signed-in Codex CLI. Configure `RBRIDGE_PYTHON` and `RBRIDGE_CODEX` if the executables are outside your search path. Use `/exit` to return to R.

```r
library(RBridge)
bridge_talk("Why does mean(c(1, NA)) return NA?")
```

### Manual review in the current RStudio workspace

Ask for a single fenced R block. Read the full block before accepting the local prompt. Only `y` or `yes` runs the code, with your R account's full permissions. Press Return to skip. Use `bridge_talk(execute = FALSE)` for text only. Non-interactive requests never run replies.

```r
bridge_talk("Create scores with 3, NA and 7, then print the mean ignoring NA.")
```

Objects remain in the global environment and plots use the current device. An active workspace bridge logs approved operations. A failure may leave partial changes. The displayed output stays local by default. To send the preview back to the originating agent, enter `/result` with an optional question before your next message. When several agents reply, use `/run @review` to select a single block for approval.

### Automatic follow-up in one chat

```r
bridge_talk("Inspect the objects, check their dimensions, then summarize.", auto = TRUE)
```

Type `AUTO` once in the R console. Use only with a trusted agent in an appropriate workspace. This grants full R privileges including file and network access. Up to 50 visible object names and a preview of each result or error (up to 3000 characters plus a truncation notice) go to that agent automatically. Code can access more data than the preview. No rollback. Each step may incur provider usage.

Use `/auto` to opt in during a chat. The grant is pinned to the default Codex or one registered name. Broadcast, routing to other agents and sharing are disabled while active. Use `/manual` or `/clear` to revoke and reset, or interrupt or exit to end the chat. `max_steps = 5L` limits executed blocks per question (1–50), not time or operations inside a block. Exact repeated blocks within a question are skipped. Manual review is still the default.

### Multiple agents

For two independent responses, start a temporary session with `bridge_duo()`. The default pair uses two Codex conversations on the same account. Each agent can incur model usage.

```r
answers <- bridge_duo("How would you test a function on empty input?", chat = FALSE)
answers[["review"]]
```

To choose a second provider, use `second = "claude"` with a separately configured Claude Code CLI. Set `RBRIDGE_CLAUDE` to its executable if needed. Both providers will receive the question.

For a longer session, register named agents on one listener.

```r
bridge_listen()
bridge_register("review", backend = "codex", instructions = "Check assumptions.")
bridge_agents()
bridge_talk()
bridge_chat_stop() # after /exit
```

| Console input | Effect |
|---|---|
| `@codex Write a function` | Address one agent for this turn |
| `/share @review Check the code` | Include the previous answers in the question |
| `@all What about empty input?` | Ask every available named agent |
| `/agents`, `/clear`, `/exit` | Show agents, clear histories, or return to R |

Chat sends the text you enter to the selected providers. Auto mode also shares workspace names and bounded output previews. The chat listener has no R execution endpoint. In interactive R, the console can run one approved R block in your current workspace. External commands run with your local permissions, so register only trusted programs.

## Connect a local workspace client

```r
library(RBridge)
start_bridge()
bridge_status()
system.file("python", "rbridge_client.py", package = "RBridge")
```

From the project directory, substitute the returned Python script path below. The bundled client uses Python's standard library.

```sh
python rbridge_client.py --session
python rbridge_client.py --objects
python rbridge_client.py -c "sum(1:10)"
```

Call `stop_bridge()` in R when finished. A workspace token grants code execution as your R user. Keep tokens, logs and generated files out of source control. Never expose these ports to a network.

| Service | Loopback port | Purpose |
|---|---:|---|
| `start_bridge()` | 18765 | Live R or RStudio workspace |
| `bridge_listen()` | 18766 | Text exchange with named agents |
| `bridge_serve()` | 18768 | Separate non-interactive R process |

## Development

From the directory containing the checkout, use a fresh library for testing. Set `RBRIDGE_LIBRARY` to its absolute path and `RBRIDGE_RSCRIPT` to the matching Rscript executable. Install the suggested R packages for the full test suite.

```sh
R CMD build --no-manual --no-build-vignettes --md5 rstudio-bridge
R CMD check --no-manual --no-build-vignettes --no-vignettes --no-multiarch RBridge_2.2.0.tar.gz
R CMD INSTALL --library="$RBRIDGE_LIBRARY" RBridge_2.2.0.tar.gz
python -I -B -X utf8 rstudio-bridge/tests-python/test_bridge.py
python -I -B -X utf8 rstudio-bridge/tests-python/test_talk.py
python -I -B -X utf8 rstudio-bridge/tests-python/test_multi.py
```

The integration tests use local processes and synthetic data. No model account is required.
