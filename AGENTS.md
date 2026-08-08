# RStudio Agent Bridge — Agent Interaction Protocol

> **Intended audience:** LLM agents (Claude, GPT, Gemini, etc.) that need to interact with a user's RStudio R environment.

## Overview

The RStudio Agent Bridge is a lightweight HTTP server running inside the user's RStudio session on port `8765`. Agents can execute R code, inspect the global environment, retrieve objects, and push data — all through RESTful endpoints. All executed code is logged to `agent_code_history.R`, and — when running inside RStudio — **the same code is written live into `agent_code.R`, which is open in the RStudio source pane for real-time human review**. Figures produced by the code are auto-printed so they appear in the RStudio **Plots** pane.

**Base URL:** `http://127.0.0.1:8765`

## Endpoints

### GET `/ping`
Health check. Returns `"pong"`.

### GET `/objects`
List all objects in the R global environment with metadata (and a human-readable description when one has been annotated).

**Response:**
```json
[
  {"name": "se_clean",  "type": "Seurat",    "cells": 74940, "features": 33539},
  {"name": "ma_mo",     "type": "Seurat",    "cells": 52656, "features": 33539},
  {"name": "dge_results", "type": "data.frame", "rows": 1450, "cols": 5, "description": "Macrophage_M1 DGE: Severe vs Healthy"},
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
  "output": ["  Min. 1st Qu.  Median    Mean 3rd Qu.    Max.",
             "  500.0  1230.0  1823.0  2474.0  2931.0 40103.0"],
  "new_variables": [],
  "naming_warnings": []
}
```

On error:
```json
{"success": false, "output": "object 'foo' not found"}
```

Effects of a successful `/eval`:
- The code is appended to `agent_code_history.R` **and** written live to `agent_code.R`, which is open in the RStudio source pane.
- If the expression evaluates to a plot object (ggplot, etc.), it is auto-printed so the figure appears in the RStudio Plots pane.
- `new_variables` lists any variables just created.
- `naming_warnings` flags variable names that violate the readable-naming convention (see below). **Fix them and re-assign** so the user's environment stays tidy.
- `environment_guide.md` in the working directory is refreshed to document every variable.

### POST `/attach`
Push data from the agent into the R environment. Optionally include a `description` so the environment guide stays meaningful.

**Request:**
```json
{
  "name": "agent_filtered_cells",
  "value": ["cell_A", "cell_B", "cell_C"],
  "description": "Cell barcodes passing QC filter"
}
```

**Response:**
```json
{"success": true, "output": "Assigned 'agent_filtered_cells' to .GlobalEnv"}
```

### POST `/annotate`
Attach (or update) a human-readable description to an existing variable so the environment guide documents what it is.

**Request:**
```json
{"name": "dge_results", "description": "Macrophage_M1 DGE: Severe vs Healthy (FindMarkers)"}
```

**Response:**
```json
{"success": true, "output": "Annotated 'dge_results'"}
```

### GET `/guide`
Return `environment_guide.md` — a markdown table documenting every variable in the global environment (name, type, dims, description).

### GET `/source`
Return the live agent source file `agent_code.R` (what the human is watching in the source pane).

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

## Variable Naming Convention

Variables created in the user's environment should follow **readable snake_case**:

| Rule | Good | Bad |
|---|---|---|
| lowercase + underscores | `dge_results` | `DGERESULTS`, `X` |
| descriptive, ≥3 chars | `seurat_macrophage_subset` | `x`, `df1`, `aa` |
| no spaces / no leading digit | `m1_vs_m2_markers` | `1st_res`, `my data` |

The bridge returns `naming_warnings` when a new variable violates these rules. **Always re-assign with a proper name** and (optionally) annotate it with a description via `/annotate`.

## Agent Best Practices

1. **Start with GET /objects** — know what data the user already has before writing code
2. **Use meaningful variable names** — the user will see them in their RStudio environment
3. **Annotate results** — call POST /annotate (or include `description` in /attach) so `environment_guide.md` documents every variable
4. **Check /objects frequently** — the user may have modified data between your calls
5. **Wrap complex operations** — push multi-step R code as a single /eval block with `<<-` for global assignment
6. **Handle errors gracefully** — check `success` in the response before proceeding
7. **Explain complex code** — the user reviews the live source file; add comments via `#` in the code you send

## Example Workflow (from agent's perspective)

```
1. GET /objects                    → "user has se_clean (Seurat, 74940 cells)"
2. GET /data/se_clean               → "meta columns: celltype, condition, seurat_clusters"
3. POST /eval {"code": "table(se_clean$celltype, se_clean$condition)"}
                                    → "shows Macrophage_M1 is enriched in Severe"
4. POST /eval {"code": "dge_results <<- FindMarkers(se_clean, ident.1 = \"Severe\", ident.2 = \"Healthy\", subset.ident = \"Macrophage_M1\")"}
                                    → "computed DGE"  (also shown live in RStudio source pane)
5. POST /annotate {"name": "dge_results", "description": "Macrophage_M1 DGE: Severe vs Healthy"}
                                    → "environment_guide.md now documents dge_results"
6. GET /objects                    → "now has dge_results (data.frame, 1450 x 5)"
```

## Troubleshooting

| Problem | Check |
|---|---|
| Connection refused | RStudio may not be running. Ping /ping first. |
| Object not found | Check /objects for exact variable name. |
| Code error | Read `output` in the response for R error messages. |
| Port conflict | The bridge uses port 8765 by default. |
| Source file not opening in RStudio | `rstudioapi` must be installed; if not, the file still updates on disk. |

## Security Notes

- The bridge binds to `127.0.0.1` only. Do **not** change the host to `0.0.0.0` or a LAN address — there is no authentication, and `/eval` grants arbitrary code execution.
- Treat the bridge as local-only: any process on the same machine can call it. Only run it in environments you trust.

