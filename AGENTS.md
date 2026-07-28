# RStudio Agent Bridge — Agent Interaction Protocol

> **Intended audience:** LLM agents (Claude, GPT, Gemini, etc.) that need to interact with a user's RStudio R environment.

## Overview

The RStudio Agent Bridge is a lightweight HTTP server running inside the user's RStudio session on port `8765`. Agents can execute R code, inspect the global environment, retrieve objects, and push data — all through RESTful endpoints. All executed code is logged to `agent_code_history.R` in the working directory, visible in the RStudio source pane for real-time human review.

**Base URL:** `http://127.0.0.1:8765`

## Endpoints

### GET `/ping`
Health check. Returns `"pong"`.

### GET `/objects`
List all objects in the R global environment with metadata.

**Response:**
```json
[
  {"name": "se_clean",  "type": "Seurat",    "cells": 74940, "features": 33539},
  {"name": "ma_mo",     "type": "Seurat",    "cells": 52656, "features": 33539},
  {"name": "my_result", "type": "data.frame", "rows":  150, "cols": 8},
  {"name": "x",         "type": "numeric"}
]
```

### GET `/data/<object_name>`
Retrieve a specific object from the R environment.

- Seurat objects: returns summary (cells, features, assays, reductions, meta columns)
- Data frames: returns first 1000 rows as JSON
- Vectors ≤100 elements: returns the full value
- Other types: returns metadata only

### POST `/eval`
Execute R code in the user's global environment.

**Request:**
```json
{"code": "summary(se_clean$nCount_RNA)"}
```

**Response:**
```json
{
  "success": true,
  "output": [
    "   Min. 1st Qu.  Median    Mean 3rd Qu.    Max.",
    "  500.0  1230.0  1823.0  2474.0  2931.0 40103.0"
  ]
}
```

On error:
```json
{"success": false, "output": "object 'foo' not found"}
```

The code is automatically appended to `agent_code_history.R` with a timestamp.

### POST `/attach`
Push data from the agent into the R environment.

**Request:**
```json
{
  "name": "agent_filtered_cells",
  "value": ["cell_A", "cell_B", "cell_C"]
}
```

**Response:**
```json
{"success": true, "output": "Assigned 'agent_filtered_cells' to .GlobalEnv"}
```

### GET `/code`
Retrieve the full audit trail file (`agent_code_history.R`) as plain text.

### GET `/history`
Retrieve the audit trail as JSON with metadata.

**Response:**
```json
{
  "file": "/path/to/agent_code_history.R",
  "lines": 245,
  "content": "# [2026-07-28 15:42:01]\nsummary(se_clean$nCount_RNA)\n\n..."
}
```

## Agent Best Practices

1. **Start with GET /objects** — know what data the user already has before writing code
2. **Use meaningful variable names** — the user will see them in their RStudio environment
3. **Check /objects frequently** — the user may have modified data between your calls
4. **Wrap complex operations** — push multi-step R code as a single /eval block with `<<-` for global assignment
5. **Handle errors gracefully** — check `success` in the response before proceeding
6. **Explain complex code** — the user reviews the audit trail; add comments via `#` in the code you send

## Example Workflow (from agent's perspective)

```
1. GET /objects                    → "user has se_clean (Seurat, 74940 cells)"
2. GET /data/se_clean               → "meta columns: celltype, condition, seurat_clusters"
3. POST /eval {"code": "table(se_clean$celltype, se_clean$condition)"}
                                    → "shows Macrophage_M1 is enriched in Severe"
4. POST /eval {"code": "dge_results <<- FindMarkers(se_clean, ident.1 = \"Severe\", ident.2 = \"Healthy\", subset.ident = \"Macrophage_M1\")"}
                                    → "computed DGE"
5. GET /objects                    → "now has dge_results (data.frame, 1450 x 5)"
```

## Troubleshooting

| Problem | Check |
|---|---|
| Connection refused | RStudio may not be running. Ping /ping first. |
| Object not found | Check /objects for exact variable name. |
| Code error | Read `output` in the response for R error messages. |
| Port conflict | The bridge uses port 8765 by default. |
