# RBridge 2.2.0

* Opt in with `bridge_talk(auto = TRUE)` or `/auto` for one trusted agent and one interactive conversation. Type AUTO locally to allow full R execution and automatic feedback.
* Each question includes up to 50 workspace names. Each executed block returns a bounded console preview, including failures. The default limit is five blocks per question.
* Use `/manual` or `/clear` to revoke and reset. Manual review remains the default.

# RBridge 2.1.0

* In interactive chat, approve an R block to run it directly in the current R or RStudio workspace. Press Return to skip or use `execute = FALSE` for plain text.
* Select one response with `/run @name` after asking multiple agents. Use `/result` to explicitly send the local output preview back to the agent that proposed the code.
* When the workspace bridge is running, approved chat actions share its audit trail and revision counter. No workspace credential is shared with chat clients.

# RBridge 2.0.0

RBridge is now an installable R package. Use `library(RBridge)` in R or RStudio.

* Run text conversations in the R console with `bridge_talk()`. Address individual agents, broadcast, or explicitly share the previous answer for review.
* Use `bridge_duo()` for two independent Codex roles, or explicitly select a Claude Code CLI as the second responder. No separate helper script is needed.
* Keep chat on its own loopback listener (18766). The workspace service (18765) and the standalone service (18768) require separate credentials.
* Inspect session state, preview objects, capture plots, and manage background Rscript jobs with the included Python client.

## Migrating from the original GitHub release

The old `rstudio.bridge` scripts used port 8765 without authentication. Stop any old service and review any startup lines that source those scripts before starting V2. Remove old startup lines only after keeping a backup. V2 neither modifies startup files nor exports the old `install_bridge()` and `uninstall_bridge()` helpers. The package version and the chat HTTP protocol version are independent. Chat continues to use `/v1`.
