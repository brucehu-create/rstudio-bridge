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
install.packages("httpuv")   # auto-install if not already available (CRAN)
install.packages("jsonlite") # auto-install if not already available (CRAN)

source("https://raw.githubusercontent.com/brucehu-create/rstudio-bridge/master/R/bridge.R")
source("https://raw.githubusercontent.com/brucehu-create/rstudio-bridge/master/R/utils.R")

# Start the bridge
start_bridge()
```

### Option 2: Clone & run

```bash
git clone https://github.com/brucehu-create/rstudio-bridge.git
```
Then in RStudio:
```r
source("rstudio-bridge/R/bridge.R")
source("rstudio-bridge/R/utils.R")
start_bridge()
```

### Option 3: Auto-start on every RStudio launch

```r
source("https://raw.githubusercontent.com/brucehu-create/rstudio-bridge/master/R/utils.R")

# One-time setup — adds startup script to your .Rprofile
install_bridge()

# Restart RStudio — the bridge will start automatically on port 8765
# To check if it is installed:
bridge_status()

# To remove:
uninstall_bridge()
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
| `/objects` | GET | List all objects in GlobalEnv (with descriptions when annotated) |
| `/eval` | POST | Execute R code. Body: `{"code": "..."}` |
| `/data/<name>` | GET | Retrieve an object as JSON |
| `/attach` | POST | Push data into R. Body: `{"name": "x", "value": [...], "description": "..."}` |
| `/annotate` | POST | Add a description to a variable. Body: `{"name": "x", "description": "..."}` |
| `/guide` | GET | Get `environment_guide.md` — docs every global variable |
| `/source` | GET | Get the live agent code file `agent_code.R` |
| `/code` | GET | Get full audit trail as R script |
| `/history` | GET | Get audit trail as JSON with metadata |

Full protocol documentation: [AGENTS.md](AGENTS.md)

## Security

> **⚠️ Read this before running the bridge.**

- The server **binds to `127.0.0.1` (localhost) only** by default. It is **not reachable** from the network — this is intentional and safe.
- **However, any local process** (including untrusted software on the same machine) can send `POST /eval` and execute arbitrary R code with your user privileges. The bridge has **no authentication**.
- **Never change `host` to `0.0.0.0` or a LAN IP** — that would expose full code-execution access to your network. There is no auth, so anyone on the network could run R code on your machine.
- Use the bridge only in a trusted local environment (your own machine, or a personal RStudio Server session you control).
- If you need remote access, add authentication (e.g., a token check in the `/eval` handler) before changing the bind address.

## Supported Platforms

| Platform | RStudio Desktop | RStudio Server |
|---|---|---|
| Windows | ✅ | ✅ |
| macOS | ✅ | ✅ |
| Linux | ✅ | ✅ |

## License

MIT
