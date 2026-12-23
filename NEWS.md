# RBridge 2.0.0

RBridge is now an installable R package. Use `library(RBridge)` in R or RStudio.

* Run text conversations in the R console with `bridge_talk()`. Address individual agents, broadcast, or explicitly share the previous answer for review.
* Use `bridge_duo()` for two independent Codex roles, or explicitly select a Claude Code CLI as the second responder. No separate helper script is needed.
* Keep chat on its own loopback listener (18766). The workspace service (18765) and the standalone service (18768) require separate credentials.
* Inspect session state, preview objects, capture plots, and manage background Rscript jobs with the included Python client.

## Migrating from the original GitHub release

The old `rstudio.bridge` scripts used port 8765 without authentication. Stop any old service and review any startup lines that source those scripts before starting V2. Remove old startup lines only after keeping a backup. V2 neither modifies startup files nor exports the old `install_bridge()` and `uninstall_bridge()` helpers. The package version and the chat HTTP protocol version are independent. Chat continues to use `/v1`.
