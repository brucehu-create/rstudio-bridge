# RStudio Agent Bridge

**A lightweight HTTP bridge connecting LLM agents to live RStudio sessions.**

[![R](https://img.shields.io/badge/R-%3E%3D%204.0-blue.svg)](https://www.r-project.org/)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

## What is this?

RStudio Agent Bridge starts a tiny HTTP server inside your RStudio session that allows LLM agents (Claude, GPT, Gemini) to:

- **Execute R code** in your actual environment — with all your loaded data, packages, and session state
- **Inspect your environment** — see what objects are in your GlobalEnv
- **Retrieve data** — read your data frames, Seurat objects, and variables
- **Push results** — send data from the agent into your R session

Every line of agent-executed code is logged to `agent_code_history.R`, open in your RStudio source pane for real-time review.

## Quick Start

### Option 1: Direct source (no install)

```r
source("https://raw.githubusercontent.com/rstudio-bridge/rstudio-bridge/main/R/bridge.R")
start_bridge()
```

### Option 2: R package (recommended)

```r
# Install
if (!require("remotes")) install.packages("remotes")
remotes::install_github("rstudio-bridge/rstudio-bridge")

# Auto-start in every RStudio session
rstudio.bridge::install_bridge()

# Restart RStudio — the bridge starts automatically on port 8765
```

Then in your terminal:

```bash
# Ping the bridge
curl http://127.0.0.1:8765/ping

# List objects in the R session
curl http://127.0.0.1:8765/objects

# Run R code from your agent
curl -X POST http://127.0.0.1:8765/eval \
  -H "Content-Type: application/json" \
  -d '{"code": "summary(cars$dist)"}'
```

## Why not MCP?

Existing solutions like [ClaudeR](https://github.com/IMNMV/ClaudeR) and [Rstudio-mcp](https://github.com/cafferychen777/Rstudio-mcp) use the Model Context Protocol (MCP), which requires a heavy protocol stack and operates one-directionally (agent → R).

RStudio Agent Bridge uses **plain HTTP REST**:
- **Zero** external dependencies beyond `httpuv` + `jsonlite` (CRAN)
- Agent ↔ R **bidirectional** communication
- Any HTTP client works — curl, Python requests, JavaScript fetch
- ~80 lines of core R code — fully auditable

## Architecture

```
[RStudio R Session (.GlobalEnv)]
   POST /eval       GET /objects
   POST /attach     GET /data
     |
[httpuv Server (127.0.0.1:8765)]
     |
      HTTP            
     |
[LLM Agent]
  └→ Code logged to agent_code_history.R
```

## API Reference

| Endpoint | Method | Description |
|---|---|---|
| `/ping` | GET | Health check |
| `/objects` | GET | List all objects in GlobalEnv |
| `/eval` | POST | Execute R code. Body: `{"code": "..."}` |
| `/data/<name>` | GET | Retrieve an object as JSON |
| `/attach` | POST | Push data into R. Body: `{"name": "x", "value": [...]}` |
| `/code` | GET | Get full audit trail as R script |
| `/history` | GET | Get audit trail as JSON with metadata |

Full protocol documentation: [AGENTS.md](AGENTS.md)

## Supported Platforms

| Platform | RStudio Desktop | RStudio Server |
|---|---|---|
| Windows | ✅ | ✅ |
| macOS | ✅ | ✅ |
| Linux | ✅ | ✅ |

## License

MIT
