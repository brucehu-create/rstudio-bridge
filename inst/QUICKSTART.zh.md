# RBridge 2.2.0 使用指南

从原 GitHub 脚本版迁移时，先停用旧的 8765 服务，备份并核对启动文件中加载旧脚本的语句。V2 通过 `library(RBridge)` 加载，不用再逐个 `source()`。对话的 HTTP 接口仍使用 `/v1`。

RBridge 是一个标准 R 包。运行 `library(RBridge)` 只加载函数。执行 `start_bridge()` 后，受信任的本机客户端才能在当前 R 会话中读取对象或运行代码。

## 在 R 控制台与 AI 对话

```r
library(RBridge)
bridge_talk("用一个例子解释 R 中的 NA 和 NULL")
```

在 `You >` 后直接打字追问，无需引号。输入 `/clear` 清空上下文，`/exit` 或空行返回 R。用 `/paste` 开始多行输入，以 `/send` 发送或 `/cancel` 取消。脚本中可用 `answer <- bridge_talk("什么是向量？", chat = FALSE)` 获取一次回答。每次调用开始新对话，默认每轮等待 180 秒。

对话默认自动监听 `127.0.0.1:18766`，退出即关闭。R 通过本机 HTTP 读写文本，独立的 Python 进程通过标准输入输出连接已登录的 Codex CLI。同一轮连续追问共用一个临时会话，与 Codex 桌面聊天分开。输入会发给模型服务，可能消耗账户额度。默认逐次确认，不自动附上工作区对象名。不要输入密钥或敏感数据。

依赖 Python 3、R 包 curl 和 processx。可用环境变量 `RBRIDGE_PYTHON`、`RBRIDGE_CODEX` 指定可执行文件，`RBRIDGE_TALK_MODEL` 选择账户可用的模型。需要保持端口开放时先启动监听。

```r
bridge_listen()             # 也可指定 port = 18768L
bridge_chat_status()
bridge_talk("你好")         # /exit 清空对话，保留显式启动的监听
bridge_chat_stop()
```

## 自动模式

```r
library(RBridge)
bridge_talk(auto = TRUE)
```

在控制台输入一次大写 `AUTO`。在 `Auto >` 后直接提问，例如「先核对 counts 的列名和 samples 的行名。顺序一致再计算各列总计数，告诉我哪列最高。」已有对话可输入 `/auto`。无需每次输入 y 或 /result。输入 `/manual` 或 `/clear` 撤销并重置上下文，`/exit` 或中断退出对话。下次需要重新授权。

只在适合共享的工作区授权可信 Agent。代码具备当前 R 进程完整权限，包括读写对象、文件及访问网络，出错不会回滚。每个问题会附上至多 50 个非隐藏对象名，每步自动发送最多 3000 字符的控制台预览（含警告或错误，截断另标记）。预览上限不限制代码可读取或发送的数据。图形显示在本机，图像不会随文本预览上传。

每个问题默认最多执行 5 个代码块，可用 `max_steps` 设为 1 到 50。上限只计块数，单块耗时和操作数不限。相同代码块在同一问题中跳过重复执行。每次回传可能消耗模型额度。仅支持默认 Codex 或通过 `agent` 指定的单个注册角色，自动模式禁止群发、转发及切换角色。

## 逐次确认模式

```r
library(RBridge)
bridge_talk("创建 scores，含 3、NA、7。忽略 NA 求均值。")
```

当单个 Agent 提供一个完整的 R 代码块时，控制台显示代码并询问是否执行。仔细阅读后输入 `y` 或 `yes` 确认，直接回车跳过。代码以你自己的 R 进程权限执行，可修改对象、访问文件及网络，出错前已经生效的改动不会自动撤销。需要纯文字对话时使用 `bridge_talk(execute = FALSE)`。非交互调用不会运行模型代码。

- 确认后在当前会话的全局环境里执行，控制台显示结果。图形使用当前图形设备。在 RStudio 中通常可以从 Environment 和 Plots 查看。无需打开工作区 HTTP 服务。如果已经开启，代码和执行信息会写入该会话的历史与审计记录。
- `/result 如果三个数都是 NA 呢？` 会将刚才的本机输出预览连同追问发给原 Agent。预览最多 3000 个字符，可能包含错误和警告，请先核对是否有敏感内容。输入普通问题、清空或退出即丢弃待发送预览。
- 双角色或群发时，输入 `/run @review` 选取一份代码，再次阅读并确认。每轮最多选一份。仅识别一个完整、标为 r 的围栏代码块，过长或多个代码块请让 Agent 重新整理。

## 多个 Agent 共用一个端口

V2 内置 `bridge_duo("请比较 mean() 与 median()")`，默认让两个独立 Codex 会话分别回答。指定 `second = "claude"` 时会把问题同时发给 Codex 与 Claude Code，需另行准备可用的 Claude Code CLI。可通过 `RBRIDGE_CLAUDE` 指定程序路径。每个角色可能单独产生用量。快捷方式需要一个空闲的监听端口，退出后自动关闭。已有监听时用下方的手动形式。

在 R 控制台运行以下命令。只需一个登录可用的 Codex CLI，即可建立两个独立的对话角色。

```r
library(RBridge)
bridge_listen()
bridge_register("review", backend = "codex", instructions = "审阅代码，指出风险和边界条件")
bridge_agents()
bridge_talk()
```

进入 `You >` 后可依次输入以下内容。

```text
@codex 写一个 R 函数，计算向量中缺失值的比例
/share @review 审阅上一条回复中的代码
@all 你会如何处理空向量？
/agents
/clear
/exit
```

- 点名仅影响当轮。未点名时，使用调用时指定的 `agent` 或监听器默认后端。每个 Agent 单独保留自己的上下文。只有显式使用 `/share @名字 问题` 才会附上上一轮的成功回复。连续调用 `bridge_talk()` 会开始新对话。
- `@all` 按提问时的名单分发给全部可用的具名 Agent。每个被选中的 Agent 会收到问题并可能产生独立的用量。两个 Codex 角色共用登录与账户额度。注意外部 Agent 可能把消息发给其他服务商。
- `ready` 表示已找到本机 Codex 可执行文件。登录、模型和网络是否可用需要实际提问验证。`online` 表示外部客户端最近 15 秒内联系过端口。`seen_seconds` 是距离上次联系的秒数。外部适配器在线也不代表其上游模型可用。
- `/exit` 会清空对话。显式启动的监听器保留注册信息，直至在 R 中运行 `bridge_chat_stop()`。注册仅对本次监听有效。工作区端口 18765 仍按原有规则串行执行，聊天令牌不能用于提交 R 代码。

脚本可以指定一组名称。成功时返回带名称的字符向量，部分失败时保留已完成的回答，失败项为 NA，错误详情见 `attr(answers, "errors")`。全部失败时抛出错误。

```r
answers <- bridge_talk("怎样检查输入是否为空？", agent = c("codex", "review"), chat = FALSE)
answers[["review"]]
bridge_chat_stop()
```

### 接入其他本机客户端

已有 Agent 需要通过 HTTP 客户端或命令行适配器接入。打开桌面应用不会自动注册。使用外部命令前确认它可信且已配置为非交互、仅文本模式。它将以当前用户权限运行，并可自行访问文件或网络。

```r
bridge_listen()
# 方式一：替换为实际命令与参数。程序从标准输入读取 UTF-8 文本，向标准输出写回答，然后退出。
bridge_register("helper", command = "D:/tools/my-agent.exe", args = c("--stdin"))
# 方式二：自有 HTTP 客户端。将地址和专用令牌文件路径交给该客户端。
client <- bridge_register("analyst")
client$url
client$token_file
bridge_agents()
```

命令行适配器使用独立进程，按角色指令、最近 12 轮问答和当前问题构造输入。HTTP 客户端使用自己的 Bearer 令牌轮询 `GET /v1/next`。处理长任务期间每隔几秒向 `POST /v1/heartbeat` 提交 `{}`。收到 pending 为 true 时，按 id 去重，读取 instructions、history、text 并提交对应回答。每个令牌仅能读取和回复分配给该 Agent 的任务。令牌不会授予工作区权限。同一用户下的本机进程仍需相互信任。

### 兼容 0.5 的单个匿名应答程序

执行 `bridge_listen(backend = "external")`，再调用 `bridge_talk()`。此模式由另一个程序负责回答，未接入时会等待至超时。调用 `bridge_chat_status()` 可查询地址和临时令牌文件路径。只允许受信任的本机程序读取该文件。每次请求携带 `Authorization: Bearer <文件中的令牌>`，POST 使用 UTF-8 的 `application/json`。匿名应答程序不参与群发。0.6 起该令牌只用于状态、领题、心跳和回复。下表中的发题、读结果、清空及停止仅限 R 控制端。切换后端前调用 `bridge_chat_stop()`。

| 请求 | 行为 |
|---|---|
| GET /v1/status | 返回协议版本、后端和进程号 |
| GET /v1/next | 外部应答程序轮询。pending 为 true 时读取 id、text 和最近 12 轮 history |
| POST /v1/reply | 外部应答程序发送 `{"id":"原请求编号","text":"回答"}`。过期或重复编号返回 409 |
| POST /v1/heartbeat | 应答程序提交 `{}` 保持在线 |
| POST /v1/turn | R 提交 `{"text":"问题"}`，返回 id。同一时间只能有一条待答问题 |
| GET /v1/turn?id=请求编号&offset=0 | R 读取 status、delta、offset 和 error。后续沿用返回的 offset，直至 done 或 error |
| POST /v1/reset 和 POST /v1/stop | 发送 `{}`，分别清空对话和停止监听 |

## 在 RStudio 中使用

在目标项目的 Console 中运行以下命令。如果安装在自定义包库，先把该目录加入当前会话的 `.libPaths()`。

```r
library(RBridge)
start_bridge()
bridge_status()
```

可以使用 RStudio 的 Addins 菜单启动或停止服务。启动时默认打开本次会话的 `agent_code.R`。包只往专用文件追加代码，不会调用编辑器覆盖未保存内容。若编辑器未同步，可以直接读取磁盘上的文件。

| 操作 | R 命令 |
|---|---|
| 查询端口、会话编号、日志目录、令牌文件位置 | `bridge_status()` |
| 查看全局环境中的可见对象 | `bridge_objects()` |
| 更新并返回环境说明文件路径 | `bridge_guide()` |
| 列出本次会话提交的独立任务 | `bridge_jobs()` |
| 结束服务 | `stop_bridge()` |
| 查看帮助 | `help(package = "RBridge")` |

同一 R 进程可同时运行一个工作区服务和一个对话服务。多个 RStudio 会话可选不同端口，例如 `start_bridge(port = 18767L)`。若另一个项目已经占用了端口，先确认目标会话。旧版 8765、8769 服务和已有启动配置不受本包管理。

## 如何选择执行方式

**交互式运行**适合已经在 RStudio 中加载的大对象。客户端提交的 `/eval` 在当前 R 会话的 `.GlobalEnv` 中依次执行，与 Console 共享对象、工作目录和加载的包。运行期间，其他请求可能需要等待。某条指令报错时，之前的赋值仍可能生效。客户端超时后请先核对请求状态，避免重复写入。

**独立任务**适合能从文件重新读取输入的耗时脚本。需要 `processx` 3.8.0 或更高版本。任务从项目目录启动一个独立的 `Rscript --vanilla`，不复制原会话的全局对象。默认最多并发两个任务。以下示例只在任务自己的目录写一个文本文件。

```r
job_id <- bridge_submit('
  result_dir <- Sys.getenv("RBRIDGE_JOB_DIR")
  writeLines(as.character(sum(1:10)), file.path(result_dir, "result.txt"))
  cat("completed")
')
bridge_jobs(job_id)
```

任务状态有 `running`、`succeeded`、`failed`、`cancelled`。查看 `directory`、`stdout`、`stderr` 和 `exit_code` 可定位输出和错误。仅需取消仍在运行的任务时，使用 `bridge_cancel(job_id)`。有活动任务时普通停止会被拒绝，`stop_bridge(force = TRUE)` 会取消本服务启动的活动任务。请在关闭 R 会话前完成或取消任务。重启后可查看磁盘记录，不能从新进程接管原有任务。

**独立服务**供没有 RStudio 的环境使用。在单独的非交互式 R 会话执行 `RBridge::bridge_serve()`，默认端口 18768，与 RStudio 的 18765 分开。附带脚本位置由 `system.file("exec", "daemon.R", package = "RBridge")` 返回，调用参数依次为项目目录、端口、包库目录。

## 让本机客户端连接

包内含可选 Python 3 客户端，路径可在 R 中取得。

```r
system.file("python", "rbridge_client.py", package = "RBridge")
bridge_status()$project
```

在目标项目目录的终端中，将下列 `rbridge_client.py` 换成上面的完整文件路径。默认访问本机 18765。连接独立服务时添加 `--daemon`，其他端口使用 `--url http://127.0.0.1:端口`。

```text
python rbridge_client.py --session
python rbridge_client.py --objects
python rbridge_client.py -c "sum(1:10)"
python rbridge_client.py --json -c "demo_data <- data.frame(score = c(0.04996, 0.05004))"
python rbridge_client.py --data demo_data --column score --limit 10
python rbridge_client.py --plot-dir plots -c "plot(1:5)"
python rbridge_client.py --submit --wait -f task.R
python rbridge_client.py --jobs
```

客户端默认从当前项目的 `.rbridge/port-18765/token` 读取密钥。也可以用 `--project` 指定并核对本机项目。使用自定义 `state_dir` 时传入 `--token-file`。普通请求成功退出码为 0，R 执行失败为 1，连接、协议或请求错误为 2。异步提交成功只表示任务已创建，需根据最终状态判断是否完成。

- 每个写请求包含会话编号和请求编号。多个客户端可各自设置 `--client`，用 `--expect-session` 核对会话。需要检测其他客户端写入时，附上 `--if-revision` 和最近看到的版本号。该版本号不跟踪用户在 Console 中的手工改动。
- `--request-id` 可指定唯一编号，`--request` 可检查已提交请求的执行状态。服务会拒绝同一会话中重复的写请求编号。异步请求完成后还需查询 `--job` 返回的实际状态。
- 每次数据预览最多 1,000 行、256 列、8 MiB。使用 `--offset`、`--limit` 和多个 `--column` 分页。大型对象按摘要读取。Seurat 对象返回细胞数、特征数、assay、layer、降维和元数据列名。JSON 是预览格式，保存完整对象时使用 RDS。
- `--plot-dir` 通过独立 PNG 设备捕获图形。默认交互式绘图仍走当前图形设备。给图形对象赋值后，需要显式 `print()` 才会绘制。
- 老服务的兼容模式只支持本机 `--legacy --url ... -c ...`。该模式不能提供新版的会话保护。升级不会自动停用或改写旧服务。

## 安全与文件

服务只允许本机回环连接。持有令牌的客户端拥有与当前 R 用户相同的代码执行权限。只向受信任的程序提供访问，不要把密钥粘贴到对话或脚本中。跨主机访问应通过单独配置的受保护隧道。不要在共享目录或自动同步目录存放令牌。如项目目录不适合存放敏感信息，请使用 `start_bridge(state_dir = "私有目录路径")` 指定私有位置。

默认在项目的 `.rbridge` 下保存每个会话的代码、操作日志、图片和任务记录。每次启动重新生成随机令牌，正常停止时删除本次生成的密钥。外部提供的令牌由调用方管理。脚本内容会写入代码历史，避免在代码中直接嵌入凭据。按需生成的环境说明可能包含变量名和注释。

包不修改 `.Rprofile`，不自动安装依赖，也不要求运行 `source()`。Windows 命令进程缺少处理器架构变量时，包会根据当前 R 架构补入该进程的环境。系统设置保持不变。
