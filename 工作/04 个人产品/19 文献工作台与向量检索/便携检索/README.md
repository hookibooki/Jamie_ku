> 便携版更新（2026-10-15）：默认按 watch 一级文件夹各建一库，包含子文件夹，支持运行中追加，已有数据库保留。资料仓库支持各库原文预览；全文检索覆盖单字、生僻字、繁简体和全半角。MCP 新增原文与结构化提取。切分保留原文位置和父级关联，支持规则及远端窗口嵌入评分。长度明确标为估算 Token。完整说明及限制见 [README-便携版.txt](README-便携版.txt)。

> 📖 **使用指南** → [GUIDE-使用指南.md](GUIDE-使用指南.md) · 🔌 **调用指南(MCP/REST/OpenAI)** → [GUIDE-调用指南.md](GUIDE-调用指南.md)

# zvec-live

把本地向量数据库包成一个常驻服务：**桌面开关 + 托盘**管启停，**Chrome 里开网页就能用**，**本地 Agent 通过 MCP 直接调**，**文件一改就自动增量入库**，并且对外提供 **OpenAI 兼容的向量化接口**。数据层用 Python + ChromaDB 侧车，**一个资料根文件夹一个独立数据库**。

## 能力一览

1. **桌面壳（GUI + 系统托盘）** —— `zvec-live-tray.exe` 一个开关启动 / 停止整个服务：窗口里显示服务状态、端口、当前库、分块数、服务 PID、向量化后端与最近日志；**关闭窗口只收进系统托盘**，托盘图标右键可重新显示窗口、打开控制台、启停服务或退出。
2. **一库一目录** —— `watch/` 每个顶层文件夹 → `chroma-main/chroma-data/<库名>/chroma.sqlite3`；库之间完全隔离，检索可单库也可**全部库统一检索**。
3. **自动续跑向量化** —— 启动即断点续传扫描 `watch/`（已入库且内容未变的文件跳过），网页可暂停 / 继续 / 停止，显示文件数、ETA、各库明细与磁盘剩余；磁盘不足自动暂停。
4. **资料仓库全量展示** —— 不论有没有"当前库"，都展示 `watch/` 全部资料（含未向量化），三种视图（文件夹 / 列表 / Gallery）+ 徽章（已向量化 / 待向量化 / 所属库）。
5. **BAAI/bge-m3 模型档案** —— 多语言、1024 维、8K、RAG；等级 L0（RPM 2,000 / TPM 500,000）。控制台展示档案与实时限额用量。
6. **限额节流 + 超长切分** —— 滑动窗口内不超 RPM / TPM，超限排队并上报进度（而不是让上游返回 429）；单条超过 8K 词元先切分再向量化，最终仍只返回一个 1024 维向量。
7. **MCP 供本地 Agent 调用** —— `http://127.0.0.1:7788/mcp` 暴露 Streamable HTTP MCP，支持检索、入库、原文和结构化提取等工具。
8. **实时数据增量 + OpenAI 兼容向量化** —— 监听 `watch/` 目录自动入库；`POST /v1/embeddings`、`GET /v1/models` 供任意 OpenAI SDK 使用。

## 桌面壳（GUI + 托盘）

```
build-tray.cmd                    # 用 Windows 自带 csc.exe 编译，无第三方依赖
zvec-live-tray.exe                # 双击打开窗口（自带托盘图标）
zvec-live-tray.exe --selftest     # 自动化自检：启动服务 -> health -> 停止服务，退出码 0/1
```

- **开关语义 = 启停整个服务**：启动会拉起 `node src/server.mjs`（项目根目录为工作目录，自动带上 `.env`），停止会结束该进程并释放 7788 端口。停止的定位顺序是 `data/tray-service.pid` → 命令行含 `server.mjs` 的 node 进程，日志里会打印被结束的 PID。
- **关闭窗口不退出**：点窗口右上角只把窗口收进托盘（服务继续跑）；托盘菜单「退出（并停止服务）」或窗口里的「退出」按钮才会真正退出——退出前会先停止 node 服务、释放 7788 端口并删除 PID 文件。
- **托盘图标与状态**：窗口收进托盘后，通知区域显示自定义图标（深蓝圆盘，无需外部 .ico 文件）；tooltip 实时显示 运行中/已停止、当前库与端口；启动/停止服务时有气泡提示。
- **自检日志**：`--selftest` 的输出同时写到 `data/tray-selftest.log`，内容形如 `1/4 启动服务` → `2/4 health ok -> {"ok":true,...}` → `3/4 停止服务` → `4/4 端口 7788 已关闭` → `PASS`。

## 启动

双击 `zvec-live.exe`（自动打开浏览器、已在运行时只开页面、有 .env 自动加载）、双击 `zvec-live-tray.exe`（带开关与托盘）、双击 `start.cmd`，或者：

```
npm install
npm start
```

启动输出：

```
[zvec-live] console   http://127.0.0.1:7788
[zvec-live] MCP       http://127.0.0.1:7788/mcp
[zvec-live] OpenAI    http://127.0.0.1:7788/v1/embeddings
[zvec-live] embed     remote:BAAI/bge-m3
[zvec-live] sidecar   enabled (memory index ~300MB)
[zvec-live] backend  chromadb (service port 8010) · active none
[zvec-live] libraries ready: 11 个库(易藏,儒藏,...)
[zvec-live] data dir  .../chroma-main/chroma-data
[zvec-live] 数据库健康(11 个库),增量规则生效:仅内容变更的文件才重新向量化
```

> **启动顺序**：托盘 / `start.cmd` 会先拉起 ChromaDB 侧车(8010，带 `--path <数据目录>`)、再起 Node 服务(7788)。
> 侧车先独占端口再开库，第二个实例会直接退出——不会出现两个侧车同时写一份索引。
> Node 侧启动不打开任何大库（惰性），端口、控制台、健康检查立刻可用。
> 数据目录默认 `<项目>/../chroma-data`，可用 `ZVEC_CHROMA_DATA_DIR` 换盘。

## 内存与磁盘优先

- `ZVEC_SIDECAR=1`（默认）启用约 300MB 的 quicksearch 内存倒排索引（毫秒级关键词检索）；设 0 走纯磁盘流式检索、更省内存。
- `ZVEC_MMAP=1` 使用磁盘映射后端；机器内存紧张可设 `0` 用纯文件 I/O（更慢）。
- 向量库空闲 `ZVEC_IDLE_CLOSE_SECONDS` 秒后自动关闭并释放内存（默认 600；**全量向量化期间建议设 0**，否则慢速嵌入时库会被关掉）。
- 服务每 30 秒检查堆占用：逼近 V8 上限时自动暂停扫描 + 侧车落盘 + 卸载冷库，日志写明「内存偏高…主动降载」。
- `chroma-data/_cache/vector-progress.json` 保存最近一次向量化进度，刷新页面或 SSE 重连后仍可恢复显示。
- 页面显示的向量数据量按 `维度 × 4 字节 × 已完成向量数` 估算，不含 HNSW 索引和元数据。

## 精简原生构建

在 `zvec-main` 仓库根目录运行下面的 preset，可只构建核心共享库；tools、C/Python bindings 和 examples 不参与构建，Release 配置启用工具链支持时的 LTO：

```sh
cmake --preset minimal-release
cmake --build --preset minimal-release --parallel
```

## 控制台结构

`public/index.html` 是单文件 SPA（无构建步骤、无框架），用 hash 路由在十个模块间切换：

| 模块 | 路由 | 内容 |
| --- | --- | --- |
| 概览 | `#/overview` | 统计卡（库数 / 分块总数 / 资料总量 / 维度 / 增量规则）、最近更新的文件、快捷操作、向量化后端 |
| 库管理 | `#/collections` | **向量化进度面板**（开始/暂停/继续/停止 + ETA + 各库明细 + 磁盘剩余）+ 库表格（名称 / 维度 / 分块数 / 文件（已入库/应有）/ 状态）+ 切换、扫描本库、重建索引、释放内存、删除、新建库 |
| 资料仓库 | `#/files` | 全量资料（文件夹 / 列表 / Gallery 三视图）+ 排序（时间 / 文件名 / 分块数 / 朝代 / 年代 / 地点）、筛选（朝代 / 年代 / 地点 / 文件夹 / 标注 / 关键词）+ 所属库与向量化徽章 + 元数据编辑 |
| 分块浏览 | `#/docs` | 库内分块表格，点行展开完整正文 |
| 写入 / 增量 | `#/ingest` | 文本写入、文件导入（拖拽亦可）、写入进度条、watch/ 增量进度条 |
| 检索 | `#/search` | 向量 / 全文 / 混合三种模式 + 返回条数（50 / 100 / 200 / 500）+ 过滤条件 + 全部库统一检索 |
| 向量化服务 | `#/embedding` | 后端配置（Base URL / Key / 模型 / 维度 / 批量 / RPM / TPM / 单条最长词元）、预设（含 bge-m3）、测试连接、模型档案与实时限额、向量化试用进度条 |
| MCP 接入 | `#/mcp` | Streamable HTTP 地址与十个工具一览 |
| 实时事件 | `#/events` | SSE change / progress 事件流 |
| 接口参考 | `#/api` | OpenAI 兼容接口示例 + REST 接口表 + 进度事件形状 |

自动化验证依赖的稳定 DOM 契约（改版时保持不变）：

- 折叠面板：`.panel[data-panel]` + `.panel-head[role=button][aria-expanded][aria-controls]` + `.panel-body`，状态存 `localStorage["zvec.panelState"]`
- 进度条：`#progIngest` / `#progWatch` / `#progEmbed`（`role=progressbar`、`aria-valuenow`，内部 `.prog-fill` / `.prog-val` / `.prog-note`）
- 文件夹分组：`#fileList > .group[data-folder] > .group-head[aria-expanded] + .group-body > .file-row[data-source]`
- 文件排序筛选控件：`#fileSort` / `#fileOrder` / `#fileDynasty` / `#filePeriod` / `#filePlace` / `#fileFolder` / `#fileTagged` / `#fileFilter` / `#btnFileReset`
- 元数据编辑弹层：`#metaEditor`（`.on` 时可见）+ `#metaDynasty` / `#metaPeriod` / `#metaPlace` / `#metaNote` + `#btnMetaSave` / `#btnMetaSuggest` / `#btnMetaClear` / `#btnMetaClose`
- 检索与模型档案：`#inTopk`（默认 `50`）、`#modelProfileName` / `#modelProfileBody` / `#modelRateBody`
- 事件流：`#log`

## 一库一目录：每个根文件夹一个独立数据库

**约定**：`watch/` 下的**每个顶层文件夹 = 一个库 = 一个独立的 ChromaDB 目录**。

```
chroma-main/chroma-data/
├── registry.json            # 库注册表(Node 端拥有;侧车只读)
├── _cache/                  # 全局缓存(磁盘清单、向量化进度)
├── 易藏/chroma.sqlite3      # ← watch/01易藏-0195部/
├── 儒藏/chroma.sqlite3      # ← watch/02儒藏-0370部/
├── 道藏/chroma.sqlite3      # ← watch/03道藏-1689部/
└── …                        # 佛藏/子藏/史藏/诗藏/集藏/医藏/艺藏/国学大师
```

- 库 ID = 目录名 = 中文根文件夹名(如 `易藏`);每个库里只有一个 ASCII 集合 `main`,所以**结构上不可能出现"两个同名库"**。
- 数据目录默认 `<项目>/../chroma-data`,可用 `ZVEC_CHROMA_DATA_DIR` 整盘搬走(Node 与 Python 侧车都读它)。想换盘时只改这一个变量。
- `watch/` 根目录下的散篇文件归入手动库「散篇」(`ZVEC_LOOSE_LIBRARY` 可改名),不再"一篇资料一个库"。
- 启动时自动对账:`watch/` 里新出现的顶层目录 → 自动建库;消失的根目录 → 有数据只标「离线」保留,空壳幽灵库直接清理。
- **检索支持单库与全库统一**:`collection=all` 时逐库检索、按来源去重保留最高分并标注命中库;`/api/search`、`/api/vector-search`、MCP 的 `zvec_search_all` / `zvec_cross_search` 都走这条路。

```bash
GET    /api/collections            列出全部库(含 count/fileCount/watchFiles/pendingFiles/dbPath/offline)
GET    /api/libraries              同上(别名,推荐新代码用这个)
POST   /api/libraries              新建手动库，body: { name, dimension?, ifNotExists? }
POST   /api/libraries/use          切换当前库，body: { name }(分库模式下"当前库"只影响写入手感)
DELETE /api/libraries/:name        删除(purge=1 连数据目录一起删)
POST   /api/libraries/:name/close  释放该库内存(下次使用自动重开)
POST   /api/libraries/:name/reset  重建本库索引，body: { mode: 'reindex' | 'rebuild' }
GET    /api/scan/status            向量化进度(文件数/字节数/各库明细/ETA/剩余磁盘)
POST   /api/scan/start|pause|resume|stop
```

- **没有"默认库"**:库集合完全由 `watch/` 顶层目录决定。`GET /api/health` 的 `collection` 在未指定时是 `null`,控制台显示「全部库（N 个）」。
- 分库数据完全隔离:写入按来源所在根文件夹路由,检索可单库也可全库统一。

### 启动后自动续跑向量化

- `ZVEC_SCAN_AUTOSTART=1`(默认)时,服务启动约 8 秒后自动开始扫描 `watch/`,**断点续传**:已入库且内容(sha1)未变的文件跳过,只处理新增/变更的文件;`ZVEC_SCAN_START_DELAY_MS` 可调延迟。
- 扫描是**单worker + 可暂停**:`ZVEC_SCAN_CONCURRENCY`(默认 2)控制同时向量化的文件数;内存/磁盘压力大时按**字节进度**暂停,磁盘剩余空间低于 `待处理字节 × 4.5 + 2GB` 时自动暂停并提示(`/api/scan/status` 的 `note`)。
- 网页「库管理 → 向量化进度」可开始/暂停/继续/停止,并显示文件数、ETA、各库明细与数据盘剩余空间;(真实全量 13,353 篇 / 5.2GB,远程 BGE-M3 下约需数天,期间可随时暂停)。
- 每库的增量状态存在自己的目录里:`files.json`(已入库来源)、`manifest.json`(内容指纹)、`vector-status.json`(状态/块数)、`file-meta.json`(朝代/年代/地点标注)、`academic-tags.json`。**删库/重建会自动全量补灌**,不需要手动重置指纹。

### 从旧布局迁移

旧版本把指纹/状态/父级正文放在 `data/` 下、向量库放在单个目录里。执行一次:

```bash
node src/migrate.mjs --dry-run   # 先看报告,不改任何文件
node src/migrate.mjs             # 执行
```

迁移内容:① 按 `watch/` 顶层目录生成 `registry.json`;② 旧指纹清单/向量化状态中**确实还在新库里**的来源并入各库侧车(不在的按未入库处理,让扫描重新向量化,避免"以为已入库而永久跳过");③ `data/cache/*` → `chroma-data/_cache/`;④ 236MB 的 `data/parents.json` 与旧清单**只搬不删**,移到 `<数据目录上级>/.backup-opt-<日期>/`(新实现不再需要父级正文缓存,父级上下文由同 `parentId` 的分块实时重建)。

## 已导入文件的筛选、排序与元数据

### 文档预览 / 编辑（弹窗）

- 编辑器带工具栏：**繁→简**（繁体/异体字转简体）、**段落重排**（只处理光标所在段落）、**全文重排**（繁转简 + 统一段落空行/缩进），右侧实时显示字数与段数；Ctrl/⌘+S 保存、Esc 关闭。转换由 `POST /api/reflow`（mode=`t2s`|`reflow`|`full`，基于 opencc-js）完成，段落结构保持不乱。

- **导入自动归类**：控制台选择/拖入文件导入时，按文件类型自动归入「导入/类别」文件夹（Markdown/文本/数据/表格/日志/网页/配置/其他），文件视图按文件夹分组展示；文件逐个提交（分批），避免多个大文件一次打包撑爆请求体（服务端 `express.json` 上限已从 32MB 提到 256MB）。
- 文件列表每一行都有「预览/编辑」按钮：弹出窗口显示该来源的全文（按 `chunkIndex` 合并、自动去掉相邻分块的句子级重叠，避免预览/编辑时句子重复）。
- 可直接修改标题与正文，保存 = 增量重写：不变的分块按 id 去重跳过、新增分块写入、多余旧分块清理（实测避免了大文件保存丢块问题；`zvec` 的 filter 删除会在 id 索引留墓碑导致重插报 `ZVEC_ALREADY_EXISTS`，因此删除改为按 id 精确删除）。
- 接口：`GET /api/file?collection=&source=`（取全文）、`POST /api/file`（保存，正文留空 = 删除该来源）。


`GET /api/files` 支持：

| 参数 | 取值 | 说明 |
| --- | --- | --- |
| `sort` | `time`（默认）/ `name` / `chunks` / `dynasty` / `period` / `place` | 时间按最后写入、文件名按 source、朝代按历史时间线、年代按起年数字、地点按字典序 |
| `order` | `desc`（默认）/ `asc` | 升降序 |
| `folder` / `dynasty` / `period` / `place` | 字符串 | 精确筛选（AND 组合） |
| `tagged` | `yes` / `no` | 是否人工标注过 |
| `q` | 关键词 | 匹配来源、标题、朝代、年代、地点 |

返回值里每个文件带四组元数据字段：

- `meta` —— 人工保存的值(存在**该资料所属库**目录下的 `file-meta.json`)
- `suggest` —— 从文件名猜出来的建议值
- `effective` —— **生效值：人工标注优先，否则用建议**，排序与筛选都用它
- `labeled` —— 是否为人工标注（决定徽章显示「已标注」还是「未标注 · 有建议」）

大目录友好的查询参数：`limit` / `offset`(分页)、`compact=1`(紧凑字段，单条约 200 字节)、`group=0`(不返回文件夹分组)、`facets=0`(不算分面)。控制台「资料仓库」用 `2000/页 + compact` 逐页取全量(13,353 篇约 650ms、~3MB),所以**任何视图都展示全部资料,不存在"只显示一部分"**。

配套接口：

```bash
GET  /api/file-meta?source=       读取某条资料的标注(按来源自动定位库)
POST /api/file-meta               保存，body: { source, dynasty?, period?, place?, note?, library? }
```

侧车存储的好处是**打标不需要重建索引**，改完立即在列表里生效。排序与筛选的一个统一规则是：**没有值的条目一律沉底**（朝代 / 年代 / 地点为空时排在最后），避免未标注文件插到已知时间线中间。

## 检索返回条数

- 不带 `topk`：默认 **50** 条。
- 可放大到 **500**（`POST /api/search`、`POST /api/vector-search`）。
- `topk` 小于 1 或大于 500：直接 `400`，错误信息写明上限。
- MCP `zvec_search` 的 schema 同步为「默认 50，最大 500」，控制台检索视图提供 50 / 100 / 200 / 500 四档。

## 向量化模型档案与限额

当前推荐后端 **BAAI/bge-m3**：

| 项目 | 值 |
| --- | --- |
| 能力 | 多功能、多语言、多粒度文本嵌入 |
| 检索方式 | 密集检索 + 多向量检索 + 稀疏检索 |
| 语言 | 100+ 种，跨语言检索表现好 |
| 输入 | 短句到最长 **8192 词元**（8K） |
| 向量维度 | **1024** |
| 场景属性 | 多语言 · 1024 维 · 8K · RAG |
| 基准 | MIRACL、MKQA 领先；MLDR、NarrativeQA 长文档检索 |
| 等级 / 限额 | **L0：RPM 2,000、TPM 500,000** |

`GET /api/embedding` 返回 `modelProfile`（上表内容）与 `rate`（实时用量）：

```json
{
  "modelProfile": { "id": "BAAI/bge-m3", "languages": "100+", "dimension": 1024,
    "maxInputTokens": 8192, "retrieval": ["dense","multi-vector","sparse"],
    "tags": ["多语言","1024 维","8K","RAG"], "benchmarks": ["MIRACL","MKQA","MLDR","NarrativeQA"],
    "tier": "L0", "limits": { "rpm": 2000, "tpm": 500000 } },
  "rate": { "windowMs": 60000, "usedRequests": 0, "usedTokens": 0, "queued": 0, "splitInputs": 0 }
}
```

**节流**：RPM / TPM 采用滑动窗口令牌统计（窗口默认 60 秒，`ZVEC_EMBED_RATE_WINDOW_MS` 可调）。额度不足时请求**排队等待**并推送 `progress`（`phase: 'wait'`，附 `note: 排队等待上游额度`），不会把上游的 429 抛给调用方。三个上限都可配置：

```
ZVEC_EMBED_RPM=2000            # 每分钟请求数
ZVEC_EMBED_TPM=500000          # 每分钟词元数
ZVEC_EMBED_MAX_TOKENS=8192     # 单条最长词元，超出自动切分
```

控制台「向量化服务」页也能改这三项（保存即时生效），并显示窗口内用量、剩余额度、排队数与超长切分统计。本地哈希模式（`baseUrl` 留空）不联网、不节流、不切分。

**超长切分**：单条输入超过 `maxTokens` 时，先按句末标点 / 段落边界切片，分别向量化，再对多片向量求平均并归一化——**一个输入始终对应一个 1024 维向量**，调用方无感。

## OpenAI 兼容向量化接口

```bash
curl http://127.0.0.1:7788/v1/embeddings \
  -H "Content-Type: application/json" \
  -d '{"model":"BAAI/bge-m3","input":["文本一","文本二"]}'
```

返回标准 OpenAI 形状：`{ object: "list", data: [{ object, index, embedding }], model, usage }`。`input` 支持字符串或字符串数组，`dimensions` 会透传给上游。

- `GET /v1/models` 列出可用模型 id，`GET /v1/models/:id` 取单个。
- 请求头临时改用别的上游：`x-embedding-base-url`、`x-embedding-api-key`、`x-embedding-model`。
- 点名 `model: "zvec-local-hash"` 会强制使用内置离线向量器，方便对比本地 / 远程。
- 辅助接口：`GET /api/embedding`（后端状态 + 模型档案 + 实时限额）、`POST /api/embedding/test`（连通性自检）。

## 配置真正的向量化模型

默认不联网：内置字符 n-gram 哈希向量器（1024 维），零 Key 跑通全链路，但相似度是字面重叠而非语义。要语义检索，复制 `.env.example` 为 `.env` 填：

```
ZVEC_EMBED_BASE_URL=https://api.siliconflow.cn/v1
ZVEC_EMBED_API_KEY=sk-xxxx
ZVEC_EMBED_MODEL=BAAI/bge-m3
ZVEC_EMBED_DIM=1024
ZVEC_EMBED_RPM=2000
ZVEC_EMBED_TPM=500000
ZVEC_EMBED_MAX_TOKENS=8192
```

然后 `npm run start:env`。**注意**：向量维度在首次建库时写进注册表，换模型（维度不同）需新建库或删掉该库目录重建。


### 向量库持久化与内存策略
- 向量库为本地持久化文件(`chroma-data/<库>/chroma.sqlite3`，ChromaDB 打开即写入 WAL)；
- **一库一目录**:每个根文件夹一个独立数据库,互不影响;
- **按需加载**：首次检索时打开，**空闲自动释放内存**(`ZVEC_IDLE_CLOSE_SECONDS`；全量向量化期间建议 0)，顶栏「释放内存」一键归还，库列表里也可逐库释放；
- **内存护栏**：服务每 30 秒检查一次堆占用，逼近 V8 上限(约 4GB)时主动降载——暂停扫描 → 侧车落盘 → 卸载冷库，并写日志。宁可"暂时变慢",不会"整个服务消失";
- **轻量实时检索**：`GET /api/quicksearch?q=` 在 `ZVEC_SIDECAR=1` 时用常驻内存倒排索引(约 300MB,毫秒级)；`ZVEC_SIDECAR=0` 时走磁盘流式路径。

### 内存暴增的三项治理（mmap / 阶段峰值 / embedding 分离）
- **mmap 与磁盘模式（已开启，显式化）**：zvec 默认即启用 mmap（`ZVecCollectionOptions.enableMMAP`，`@default true`，见 `node_modules/@zvec/zvec/src/index.d.ts`）；数据为磁盘持久化（WAL + 文件索引），mmap 是内存映射文件而非全内存加载。`src/config.mjs` 新增 `mmap` 配置（环境变量 `ZVEC_MMAP`，默认 1，0=纯文件 I/O），`src/store.mjs` 的 `ZVecOpen / ZVecCreateAndOpen` 显式传入 `{ enableMMAP }`。检查：启动日志 `mmap: enabled/disabled`、`/api/stats` 的 `ioBackend`。
- **阶段峰值检测 + 离线构建**：新增 `src/memprof.mjs`（每 2s 采样 rss/heapUsed，`mark(phase)` 打标）与 `GET /api/memprof`（各阶段峰值 start/open/ingest/query/release）；服务启动**不重建索引**（懒加载，只 `ZVecOpen` 已落盘索引）。大索引的构建/优化用 `node scripts/build-index.mjs <库名> [--optimize]` 在**独立进程**完成，报告构建峰值 RSS 与关闭后回落——构建峰值移出常驻服务进程。
- **embedding 进程分离**：embedding 全部走远端 API（DashScope 兼容 `/v1/embeddings`，`data/settings.json` 或环境变量 `ZVEC_EMBED_BASE_URL / API_KEY / MODEL / DIM`），服务进程内**不运行本地 embedding 模型**，Zvec 只负责检索；本地 hash 仅为无 API key 时的降级（非语义向量）。启动日志确认：`embedding mode: remote:<model>`。

### 硬盘缓存文档检索（逐文档串行 + 用后即释放内存）
与「内存索引」（quicksearch，索引常驻约 300MB）并列的另一种检索模式，**零常驻索引**：
- **硬盘缓存**：文档清单（`chroma-data/_cache/disksearch-files.json`，路径/大小/mtime 元数据，约 1.7MB/万文件）持久化在硬盘，文档正文直接以 `watch/` 磁盘文件形式按需读取；
- **完整检索流程**：① `POST /api/disksearch/rebuild` 扫描 `watch/` 文本文件生成/刷新硬盘清单 → ② `POST /api/disksearch { q, scope?, limit?, caseSensitive? }` 枚举清单 → ③ **逐个文档**打开 `createReadStream`（64KB 块 + 512B 尾部重叠防跨块漏词）→ ④ 关键词子串匹配（多词 AND，命中记 ≤200 字符片段与行号）→ ⑤ **立即关闭读流、置空 Buffer**，该文档内存即被释放 → ⑥ 继续下一个文档，直到命中达到 `limit` 或清单扫完 → ⑦ 返回 `{ hits, scanned, released, ms, peakMB, currentMB, status }`；
- **内存释放时机**：单文档读完即释放（流 close + Buffer 置空 + 文档级结构离开作用域）；命中只保留截断片段、绝不保留全文；每轮迭代不跨文档累积；整轮结束峰值回落——**峰值 ≈ 单文档一次读取缓冲（64KB）**，不随文档总数增长；
- **前端**：「轻量实时检索」面板新增「硬盘流式 / 内存索引」双模式切换，硬盘模式展示扫描篇数、命中、耗时、峰值与检索后内存（如「扫描 249 篇 · 命中 20 · 峰值 389.9MB → 检索后 387.4MB（已逐个释放）」）；
- **适用场景**：内存优先（机器内存紧张/超大资料库）时用硬盘流式（慢而省）；毫秒级体验用内存索引。

### 软件正常运行保障（分库 + 自动续跑 + 内存护栏 + 单实例侧车 + 不卡死）
- **根因**（"无法启动/运行"的另一来源）：旧实现每次入库都要全量重写 247MB 的 `parents.json`（堆爆 → 进程 FATAL 退出），并且 watcher 的 `fs.watch` 会因磁盘检索等读操作产生文件事件，`syncFile → ingestDocuments` 会**主动打开大库**并补跑全量扫描。
- **父级缓存已彻底移除**：父级上下文改为按 `parentId` 从同库分块实时重建（`GET /api/fetch-context`），不再有 247MB 巨型 JSON，也没有"每次入库全量重写"。
- **切分挪进 worker 线程**（`src/chunk-pool.mjs`）：一段几 MB 的古籍正文做段落感知切分要独占 CPU 一两秒，原来会把主线程堵死——网页看起来就是"卡住/没反应"。现在切分在 worker 线程跑（`ZVEC_CHUNK_WORKERS`，默认跟随扫描并发），主线程只等消息：实测切 2MB 文本耗时 203ms，期间事件循环最大延迟 14ms，`/api/health` 全程毫秒级。
- **统计接口走缓存 + 后台刷新**：侧车是 Python 单进程，全量向量化时它常年持有 GIL 写 HNSW，"库管理"若每次都等它数 12 个库就会被拖到 1 秒以上。现在块数缓存 10 秒（stale-while-revalidate）：界面永远秒开，扫描中数字也会随入库增量修正；侧车偶尔读不动（HNSW 回填）时用本库 `files.json` 汇总并标 `≈`，绝不整块报错或空掉。
- **误判不误伤**：启动自检发现某库"损坏"时会隔 3 秒复检一次，回填中的短暂报错不会被当成损坏（避免白清指纹、几千篇资料白花钱重灌）。
- **索引"损坏"多半是假象,先无损恢复再谈重建**：真实根因查明了——本环境 ChromaDB 走 **Rust bindings**（`hnswlib` 未装），它**从不写 `index_*.bin`**，只在写入量跨过阈值（`hnsw:sync_threshold` 默认 1000）时落一份 `index_metadata.pickle`；重启时它读这份 pickle 去找不存在的 bin → 报 `Error loading hnsw index`。于是**任何超过 1000 条的库，进程一重启就"读不动"**，旧逻辑把它当损坏 → 丢库重建 → 全部重新花钱向量化。实测证明向量**一直在 sqlite 里，从未丢过**（连"强杀"后的 30k+ 条也在，删掉假 pickle 重开 6 秒回填完）。现在自愈顺序是：复检确认 → 先删掉该库 VECTOR 段目录里的假 pickle（`POST /recover`，删后重开、真读真写探测）→ 成功则**无损恢复**（日志写"删假 pickle 回填 N 条向量，无需重建重灌"，已完成文件不重排）→ 只有真删完 pickle 仍读不动才走丢弃重建（备份 `_broken-<时间戳>/` 后重建）。优雅停止时侧车也会在关库后顺手清掉各库假 pickle，下次启动不再误触发。
- **索引损坏会自己修好**：若进程在写 HNSW/压缩时被强杀（断电、任务管理器结束进程），某个库的索引可能变得读不动，之后该库每次入库都报 `Error loading hnsw index`，旧行为是"这个库永远失败下去"。现在同一个库**连续 5 次**这类错误后会自动：先复检 3 轮（间隔 4 秒，期间压缩自愈的不算）→ 确认坏了才丢弃该库索引并重建一份干净的 → 把该库文件重新排队向量化，并在界面/日志里写明原因。ChromaDB 没有"修复索引"的接口，重建是唯一可靠办法；因此复检宁严不宽（误修 = 整库白花钱重灌）。重建**不再是无路可退**：动手前先把读不动的这份索引（sqlite + 段目录）复制到 `<库目录>/_broken-<时间戳>/`（只保留最近一份），并清掉 sqlite 与所有段目录再建空索引 —— 既留下现场可查/可人工抢救，也避免"每次重建都留一份孤立段目录"的磁盘泄漏。启动自检把"不可读"判定为损坏时，日志里会写上探测到的**原始错误文本**，不再只有一个结论。
- **孤立段目录自动清理**：ChromaDB 的 `delete_collection` 只删 sqlite 里的登记，磁盘上的 HNSW 段目录（UUID 目录）会留下（实测一个库积了 4 份）。侧车启动时会跑一次清理，也可手动 `python scripts/prune-orphan-segments.py [--dry-run]`。安全策略是宁可不删：只删 UUID 形状、且**不被 sqlite `segments` 表引用**的目录；sqlite 读不出来就整个跳过（`tests/prune-orphan-tests.py` 专门盯着这条铁律）。
- **侧车由 Node 看护（不再依赖桌面壳）**：以前只有 `zvec-live-tray.exe` 会启动 python 侧车，一旦侧车崩了或被关掉，服务就会一直"侧车未响应"——检索空白、入库全失败，看起来就是"程序在跑但什么都不工作"。现在任何一次 `/health` 探不到侧车，Node 都会自己把它拉起来（`ZVEC_SIDECAR_AUTOSPAWN=1`，默认开；Python 侧的单实例护栏保证不会出现两个侧车同时写一份索引）；启动自检也会等到侧车就绪再开始，不会因为"启动竞态"漏掉损坏库的自愈。
- **看门狗不再"杀活人"（"程序跑一会儿就停了"的根因）**：托盘每 2 秒用 700ms 超时的 TCP 探测判断服务死活，只要**一次**探不到就 `Kill` 掉进程重启；而服务在忙着写/修上百 MB 的向量库时，事件循环会被占住一小会儿，端口探测就会超时 —— 于是出现实测过的死循环：**每 32 秒被杀一次**（库里留下 32 秒一个的 `_broken-*` 目录共 30 多份），自愈/向量化永远做不完，用户看到的就是"跑着跑着就停了、资料反复从头灌"。现在：连续 3 次（约 6 秒）探不到，再做两次 3 秒超时复核 + 一次 `/api/health` 仍失败，才认定服务真的停了；同时重建索引时的"旧索引备份"改成**异步复制**且默认上限 64MB（`ZVEC_INDEX_BACKUP_MAX_MB`），不再有同步上百 MB 的卡顿。
- **健康检查真的去读索引**：以前 `/dbhealth` 只做 `collection.count()`（纯元数据），HNSW 段坏了它照样报"数据库健康"——日志写着健康、每次入库却 `Error loading hnsw index`。现在会真的做一次 ANN `query`（强制加载 HNSW 段）+ `count`（空库则写入一条探针再查回来），坏了立刻能发现，自愈判断也才有意义。**注意不用 `get(include=['embeddings'])` 当探测**：Rust 回填的库上 `get` 会报 `Error finding id`，而 `query`/`count` 完全正常——那是存储层的正常差异，不是健康问题（实测踩过这个坑，恢复后的库差点被误判"不可读"）。
- **停止服务时先停写入、再关库（"资料反复重新向量化"的根因）**：以前收到停止请求就直接关库、关侧车，而扫描可能正把一批向量写进 HNSW ——侧车的 `close()` 和进行中的 upsert 撞车会留下半个段文件，下次启动就报 `Error loading hnsw index`（`Error constructing hnsw segment reader`），自愈逻辑只能丢掉整份索引重建，几千篇资料重新花钱向量化；重启频繁时看起来就是"跑着跑着就停了、资料又从头来"。现在 `shutdown` 的顺序是：先叫停扫描并让当前窗口写完（检查点在窗口之间落盘，最多等一个窗口，25 秒兜底）→ **等索引落定**（连续两次真读真写健康探测全绿，最多 20 秒，让 ChromaDB 的后台压缩/回填跑完）→ 关库 → 关侧车；侧车那边收到 `/shutdown` 也会先等"在飞请求"归零、再等 2.5 秒（`ZVEC_SIDECAR_SETTLE_SECONDS`）才 `close()`。`tests/graceful-shutdown-tests.mjs` 专门守这条：停止时确实在写、重启后索引仍读得动、已完成文件不会被重排。
- **扫描是可控的单实例 worker**：`/api/scan/{start,pause,resume,stop}` + 逐文件落盘 `files.json`/`manifest.json`（崩溃/重启后自动续跑，不重复向量化已完成的部分）；`ZVEC_SCAN_CONCURRENCY` 限制并发。
- **内容变更不留旧块**：重新向量化某个来源前先按 `source` 删旧块，避免"改了正文却还能检索到过期内容"。
- **上游限流不再等于白干（429 退避重试）**：上游 429/5xx/超时以前会让"这一批"直接失败，进而整篇文件失败，于是一个几百 MB 的文件反复从头再来。现在：可重试错误按指数退避重试（尊重 `Retry-After`，`ZVEC_EMBED_RETRIES` 默认 6 次）；一旦吃到 429，本进程的有效 TPM 额度自适应下调（×0.7，最低 20%，连续成功后再慢慢升回去），不再拿配置额度硬撞账号真实额度；单请求过大（413）把这一批对半拆开重试。界面/日志会显示"上游限流/抖动，第 N 次重试"。
- **大文件断点续传（不会再"整篇重来"）**：一个文件按 `ZVEC_EMBED_WINDOW`（默认 256 块）分窗口嵌入，每写完一个窗口就把进度落盘（`vector-status.json`: `status=partial, chunksDone=N`）；下一轮扫描**从第 N 块接着写**，分块 id 由来源+块文本派生，重复写入同一块是幂等的（不会产生重复数据）。中断的文件在"资料仓库"里显示"部分完成 x/y 块"。
- **超大文件只读开头（不再 OOM）**：460MB 的 `.md` 整份 `readFileSync` 会得到近 1GB 的宽字符字符串，分块期间再翻几倍 → 进程被系统杀掉（表现就是"跑着跑着服务没了"）。但入库本来就有 `ZVEC_MAX_CHUNKS_PER_FILE`（默认 5000 块）上限，所以现在按上限算出所需字符数、只读文件开头一段（读不到上限才翻倍重读），切分器也在达到上限时提前停止 —— 存进库的前 N 块与整份读取**逐块完全一致**（`tests/head-read-tests.mjs` 有对照断言）。
- **绝不允许两个进程同时写同一个库（"跑着跑着就停了"的根因）**：端口被占用时 `listen` 抛出的 `EADDRINUSE` 原来会被顶层 `uncaughtException`「忽略并继续」吞掉，于是出现**僵尸实例**：它不监听端口（界面上完全看不到它），却在同时扫描、同时写 `files.json`/`manifest.json`/`vector-status.json`，和真正的实例互相覆盖；两份元数据打架会让启动自检把库判成 HNSW 损坏 → 整库重建 → 资料从头重灌，同时桌面壳看到端口时通时不通就会不停「停止→重启」。现在：启动时先探一次 `/api/health`，端口上已有 zvec-live 就**立即退出**；`listen` 阶段的 `EADDRINUSE` 也直接退出（不再被吞）。确实需要多开时用 `ZVEC_ALLOW_MULTI=1`。
- **服务端持久日志 `data/server.log`**：桌面壳是 GUI 程序，它拉起的 node 子进程 stdout/stderr 没有控制台接收——"服务跑着跑着没了"之后连 V8 的 `FATAL ERROR: heap out of memory` 都看不到，只能靠猜。现在所有服务端输出（启动自检、续传、429 重试、未捕获异常栈……）都带时间戳写入 `data/server.log`，并在启动/结束时记录 pid、堆上限、退出码、运行时长、峰值 RSS；超过 `ZVEC_LOG_MAX_BYTES`（默认 8MB）自动轮转为 `server.log.1`。路径可用 `ZVEC_LOG_FILE` 改。
- **侧车单实例护栏**：Python 侧车先独占绑定端口再打开数据库（Windows 上 `SO_EXCLUSIVEADDRUSE`），第二个实例直接退出，杜绝两个侧车并发写同一份 HNSW 索引导致的反复损坏。
- **sidecar 开关**：`ZVEC_SIDECAR=1`(默认)启用内存关键词索引；0 则纯磁盘检索、更省内存。

### 文档库列表与点击按需加载（无需打开大库）
- `GET /api/watchfiles?limit=&scope=`：从硬盘清单（`chroma-data/_cache/disksearch-files.json`，仅元数据）返回 `watch/` 文件列表（`source/title/size`，total=13,353 级）；
- `GET /api/watchfile?rel=&maxBytes=&offset=`：**按需分页**读取 `watch/` 原文（默认 256KB/页、上限 4MB），不触碰向量库、不触发大库打开；路径穿越防护（`../` 拒绝）；
- 前端「资料仓库」视图：集合未打开时展示 `watch/` 原文列表（非「集合尚未加载」占位），点击任意文档 → 弹窗按需加载正文 +「加载更多」分页追加；编辑/保存仍走向量库路径。

### 检索按需加载（只加载与本次检索相关的文档）
- **硬盘流式**（disksearch）：逐文档读取、匹配后立即释放内存、命中只存 ≤200 字符片段——检索期间内存 ≈ 服务基线 + 单文档 64KB 缓冲，不随命中数/扫描数累积；
- 命中项带「查看」按钮：点击**仅加载单篇**命中文档正文（`/api/watchfile` 按需分页），不缓存全部命中文档；
- 实测：检索「康熙」扫描 249 篇命中 20，峰值 101.3MB → 检索后 99.7MB（vs 服务基线 ~99MB，几乎零增量）；E2E 全程 History 未打开（`open=false`）。
## 接入本地 Agent（MCP）

Streamable HTTP 端点 `http://127.0.0.1:7788/mcp`，支持 HTTP MCP 的宿主直接填这个 URL。工具一览：

连接说明：**同时支持有状态与无状态客户端**——管理 `mcp-session-id` 的宿主走会话通道；无状态 agent（每次请求不带 session id）自动走 stateless 通道（每请求独立处理，不校验 session，不再 400 拒绝）。`zvec_search` / `zvec_ingest` / `zvec_delete` / `zvec_list` 在向量集合**未打开**时快速失败并提示（不自动打开大库、不阻塞 agent）；全库即时关键词检索请用 `zvec_disk_search`。

- `zvec_search(query, mode, topk, filter, collection)` —— `mode` 取 `vector` / `fts` / `hybrid`；`topk` 默认 50、最大 500。
- `zvec_ingest(documents[], collection)` —— 每条含 `text` 及可选 `id`/`source`/`title`/`kind`/`noChunk`/`vector`。
- `zvec_embed(input, dimensions)` —— 直接调用向量化后端取向量。
- `zvec_delete(ids[] | source, collection)`。
- `zvec_collections()` / `zvec_create_collection(name, dimension, use)` / `zvec_use_collection(name)` / `zvec_drop_collection(name, confirm)`。
- `zvec_stats(collection)` / `zvec_list(limit, collection)`。
- `zvec_disk_search(q, scope?, limit?, caseSensitive?)` —— **对全部 watch/ 文档**按需检索（逐文档流式、用完即释放、不打开向量库），返回 `hits`（source/title/line/snippet）+ `scanned/released/ms/peakMB/currentMB`。
- `zvec_watch_list(scope?, limit?, offset?)` —— 文献库目录（仅元数据：source/title/size/mtime，来自硬盘清单，不加载正文）。
- `zvec_watch_read(rel, offset?, maxBytes?)` —— 按需读取单篇正文（分页/截断，默认 256KB/页、上限 4MB，不打开向量库）。
- `zvec_extract_context(q, scope?, limit?, contextChars?)` —— 对**全部 watch/ 文档**检索并提取每个命中的扩展上下文片段（默认 400 字符、上限 1000），不打开向量库。
- `zvec_save_context(q, filename?, scope?, limit?, contextChars?)` —— 提取上下文并**以 Markdown 样式保存到本地** `data/notes/`（`# 标题` + 元数据 + 每命中 `## 来源（第 L 行）` + `> 引用块` + `---` 分隔线），返回保存路径。
- `zvec_tutor_guide(topic?, query?, limit?)` —— **论文写作指导助手**：查询 `watch/tutor` 蒸馏出的指导知识库（`data/tutor/knowledge.json`），按主题/关键词返回要点与来源。
- `zvec_tutor_distill(force?)` —— 手动蒸馏 / 自我升级（增量：只处理变化文档；`force` 全量重建）。
- `zvec_tutor_status()` —— 指导知识库状态（版本 / 条目 / 文档数 / 最近变更）。

### watch/tutor 论文写作指导助手（蒸馏 + 资料库 + 自我升级）
- **文件夹结构**：
  - `watch/tutor/` —— 放入论文写作资料（范文/指南/规范/笔记，`.md .txt .json …` 递归）；
  - `data/tutor/knowledge.json`（结构化知识：主题/要点/来源/权重）、`guide.md`（人可读指导手册）、`version.json`（迭代记录）、`v{n}.knowledge.json`（历史快照）。
- **蒸馏流程**：扫描 tutor 文档 → 文本清洗 → **通过第三方 LLM API 蒸馏**（OpenAI 兼容 `/chat/completions`，`data/settings.json` 的 `llm` 字段或 `ZVEC_LLM_BASE_URL / ZVEC_LLM_API_KEY / ZVEC_LLM_MODEL` 环境变量配置；默认模型 `Qwen/Qwen2.5-7B-Instruct`）——大模型提炼主题与要点 → 增量合并去重（hash 指纹）→ 输出知识库与指导手册；**未配置 LLM 或调用失败时自动回退本地规则**（离线不中断，状态见 `distillMode: llm|local`）。
- **资料库**：`watch/tutor` 位于 `watch/` 内，自动被 `/api/watchfiles`（目录）、`/api/disksearch`（全库检索）、`zvec_disk_search` 覆盖——tutor 资料同时参与资料库建设。
- **自我升级**：增量蒸馏（manifest 指纹，只处理变化文档）+ 定时自动重蒸馏（默认每 6 小时，`ZVEC_TUTOR_AUTO=0` 关闭、`ZVEC_TUTOR_AUTO_INTERVAL_MS` 调整）+ 版本化快照（保留最近 5 版，可回滚审计）；启动 30 秒后自动首次蒸馏。
- **界面（tutor 写作指导面板）**：左侧导航「tutor 写作指导」→ 展示蒸馏知识库状态（`蒸馏 LLM · 模型 · v版本`、文档/条目数、最近变更）、**tutor 全部文件列表**（分页浏览，点击任意文件按需预览/编辑）、「蒸馏 / 升级」按钮；面板内提供**蒸馏模型配置**（Base URL / 模型 / API Key，保存后写 `data/settings.json` 的 `llm` 字段并即时生效——留空 = 本地规则蒸馏），配置入口即 `GET/POST /api/settings/llm`。

## 实时增量的两条通路

**文件监听**：把资料丢进 `watch/`，支持 `.md .markdown .txt .json .csv .log .html .htm .xml .yaml .yml`。改文件 → 只写变化的分块并清掉旧版本残留；删文件 → 按 `source` 清掉全部向量。监听目标库在**首次出现当前库时绑定并锁定**（也可用 `ZVEC_WATCH_COLLECTION` 指定）：启动时若还没有任何库，日志会提示「将绑定到第一个变为当前库的库」，之后切换当前库也不会把文件灌错地方。

**HTTP 推送**：写入后所有连着 `GET /api/events` 的页面收到 `change` 事件。

写入是幂等的：分块 id 由 `source + title + 分块内容` 的哈希决定，重复投喂同一份内容会被跳过。

## 分块与索引策略（保证语义与段落完整）

分块质量直接决定检索质量，所以切块不是按固定字数硬切：

- **先去标记**。OCR 产物（如 PaddleOCR 转出的 Markdown）夹带大量 `<td style=...>` 表格标签，占比可到四成。这些标签对语义毫无贡献却会主导向量方向，入库前统一剥掉：单元格边界转成 `|`，段落/表格/标题标签转成换行，其余标签丢弃。
- **段落优先，不跨段**。以空行为段落边界切分，**一个段落不会被拆到两个块里**；段落本身也绝不会丢——短段落并入相邻块而不是被丢弃。
- **块边界落在句末**。超长段落才切分，且只在句末标点（`。！？；`）或段落边界处断开，任何一块都不会从半句话开始。
- **重叠是完整句子**。块之间的重叠取「上一块末尾的完整句子」，不再按字符数硬截，避免出现半句重复。
- **标题与正文同块**。Markdown 标题连同紧随其后的正文一起成块（正文还前缀所属章节标题），段落脱离标题很难定位。
- **表格与代码原子化**。表格行、``` 代码围栏不会被切开，整块进出。
- **丢弃表格残渣**。清洗后仍以单元格碎片为主（竖线多、汉字少）的块直接不入库，它们对星名查询的干扰很大。

这套规则由 `tests/chunk-tests.mjs` 覆盖（段落不跨块、段落不丢、边界在句末、重叠为完整句子、标题同块、表格行与代码围栏不切开、短段合并、确定性、无标点退化、中英混排等）。

**语义 + 标点边界分块模块（`src/chunk.mjs`，独立可复用）**——明确的两层边界策略：
- **一级语义边界**：空行分段落（段落不跨块）；`#` 标题逐行识别为章节起点（标题与其正文同块，正文前缀标题便于定位）；
- **二级标点边界**：语义结束标点 `。！？；…!?;` 作为句界（**顿号、逗号、冒号等"语义未结束"标点不切分**）；超长段落（>800 字）先按句界切成句群；
- **组装规则**：贪心合并相邻语义单元至 `maxChars`（默认 600），块边界优先落在「段落边界 > 标题边界 > 句号边界 > 词边界」——**任何块都不从半句开始**；
- **兜底**：超长且无标点的连续文本按字符硬切保证终止；过小残段（< `minChars`）并入上一块，仅语义标题章节允许短块；
- 用法：`chunkBySemantic(text, { maxChars, minChars, withHeadingPrefix })`；辅助函数 `splitSentencesByPunct` / `toSemanticUnits` / `assembleBlocks` 可单独调用；单测 7/7 通过（分句正确、标题独立、块以句末标点收尾、无碎片）。

入库后必须跑一次 `POST /api/optimize` 把 HNSW 索引建起来。`GET /api/stats` 里的 `indexCompleteness.embedding` 到 1 才算建好；为 0 时向量检索会退化成扫描，返回结果与查询无关。**换向量模型后不要复用旧库**：不同模型的向量不在同一空间。

**进度事件**：`GET /api/events` 会推送 `progress`，控制台的进度条就是靠它渲染的：

```
{ type: 'progress', jobId, origin: 'ingest' | 'watch' | 'embed', phase: 'start' | 'chunk' | 'embed' | 'wait' | 'done',
  done, total, percent, source, collection }
```

watch 文献库扫描还会附带 `filesDone/filesTotal`、`vectorCount`、`vectorBytes`、`currentFile`；
控制台会用文件、向量、磁盘和当前任务图标展示这些指标。最近一次状态也可通过
`GET /api/vector-progress` 读取，返回的数据会持久化到 `chroma-data/_cache/vector-progress.json`。

`POST /api/ingest` 与 `POST /v1/embeddings` 都接受可选 `jobId`（非 OpenAI 标准字段，标准客户端可忽略），响应回带同一个 id，前端据此只认自己发起的任务；`watch/` 目录的自动同步以 `jobId: null` 推送。`phase: 'wait'` 表示正在排队等上游额度（限额节流）。

**API 参考**：`GET /api/files` 返回当前库的文件清单，按 `source` 的目录部分分组：

```json
{ "ok": true, "collection": "notes", "total": 1234, "fileCount": 8, "totalFiles": 9,
  "sort": "dynasty", "order": "asc", "filters": { "dynasty": "清" },
  "facets": { "dynasty": [{ "value": "清", "count": 3, "suggested": 1 }], "period": [], "place": [], "folder": [] },
  "folders": [{ "folder": "(root)", "fileCount": 2, "chunkCount": 120,
    "files": [{ "source": "a.md", "title": "a.md", "chunks": 60, "updatedAt": "...",
      "labeled": true, "effective": { "dynasty": "清", "period": "1736", "place": "" },
      "meta": { "dynasty": "清", "period": "1736", "place": "", "note": "" },
      "suggest": { "dynasty": "清", "period": "1736", "place": "" } }] }] }
```

`facets` 里的 `count` 是该值下的文件数、`suggested` 是其中「只靠文件名建议」的数量（用于提示还有多少条待人工确认）。删除某个文件来源走 `POST /api/delete { source }`。

## HTTP 接口

- `GET  /api/health` —— 存活、向量化模式、当前库（无库时为 `null`）
- `GET  /api/stats?collection=` —— 分块数、维度、索引完整度、I/O 后端
- `GET  /api/vector-progress` —— 文献库向量化进度、文件数量、已完成向量数量与向量数据量
- `GET  /api/collections` `POST /api/collections` `POST /api/collections/use` `DELETE /api/collections/:name`（删除不需要 `force`）`POST /api/collections/:name/close`（释放集合内存）
- `GET  /api/docs?limit=N&collection=` —— 列出分块
- `GET  /api/files?collection=&sort=&order=&folder=&dynasty=&period=&place=&tagged=&q=` —— 文件清单（排序 / 筛选 / 分面 / 元数据）
- `GET  /api/file-meta?collection=` `POST /api/file-meta` —— 文件元数据侧车（朝代 / 年代 / 地点 / 备注）
- `POST /api/ingest` —— `{ documents: [...], collection?, jobId? }`，响应回带 jobId，写入期间推送 `progress`
- `POST /api/search` —— `{ query, mode, topk, filter, collection? }`，`topk` 默认 50、上限 500
- `POST /api/vector-search` —— `{ vector, topk, filter? }`，直接送向量（`topk` 同上）
- `POST /api/fetch` —— `{ ids }` 按分块 id 取回
- `POST /api/delete` —— `{ ids: [...] }` 或 `{ source }`
- `POST /api/optimize` —— 合并段、优化索引
- `GET  /api/events` —— SSE 事件流
- `GET  /api/settings/embedding` `POST /api/settings/embedding` `POST /api/settings/embedding/test` `DELETE /api/settings/embedding` —— 向量化后端配置（含 rpm / tpm / maxTokens）
- `GET  /v1/models` `POST /v1/embeddings` —— OpenAI 兼容
- `GET  /api/embedding` `POST /api/embedding/test`
- `POST/GET/DELETE /mcp` —— MCP Streamable HTTP

## 自检

```
node tests/chroma-service-tests.py   # Python 侧车:分库隔离/计数缓存/单实例/假 pickle 无损恢复/优雅退出(26 项)
node tests/library-registry-tests.mjs # 库注册表:一目录一库/幂等/散篇路由/幽灵库清理/离线保护(14 项)
node tests/graceful-shutdown-tests.mjs # 停止服务:先停写入再关库 → 重启后索引仍读得动(13 项)
node tests/smoke-e2e.mjs             # 端到端(隔离环境):一库一目录 → 单实例护栏 → 服务端日志 → 自动续跑 → 全量目录 → 重建 → 统一检索 → 不卡死 → 优雅关闭(33 项)
node tests/chunk-tests.mjs           # 切分语义与段落完整性（20 项）
node tests/chunk-pool-tests.mjs      # worker 线程切分:结果一致/不阻塞主线程/并发不串号(7 项)
node tests/repair-tests.mjs          # 索引损坏自愈:阈值/只修一次/成功清零/入库不完整也算(12 项)
python tests/prune-orphan-tests.py   # 孤立段目录清理:登记在册的绝不删/sqlite 读不出就跳过(9 项)
node tests/embed-retry-tests.mjs     # 上游重试:429 退避(尊重 Retry-After)/502/400/413 拆批/限流降速(17 项)
node tests/resume-tests.mjs          # 大文件断点续传(隔离环境+真侧车+假上游):中断落盘 → 只补剩余块 → 无重复 → 超大文件只读开头(27 项)
node tests/head-read-tests.mjs       # 大文件只读开头:截断语义 + 前 N 块与整份读取完全一致(13 项)
node tests/embed-rate-tests.mjs      # 模型档案 / RPM·TPM 节流 / 超 8K 切分
node src/migrate.mjs --dry-run       # 旧布局迁移报告（不改文件）
zvec-live-tray.exe --selftest        # 桌面壳：启动服务 -> health -> 停止服务（退出码 0）
```

`tests/smoke-e2e.mjs` 会在临时目录里造出两个根文件夹 + 真跑一遍远程嵌入(约 11 篇)，
结束时自动清理；用 `--keep` 保留现场日志。

## 目录

```
ZvecTray.cs        桌面壳源码（WinForms 开关 + 托盘 + --selftest；侧车带 --path 启动、退出走 /shutdown）
build-tray.cmd     用系统自带 csc.exe 编译出 zvec-live-tray.exe
ZvecLive.cs        旧的一键启动器源码（zvec-live.exe）
start.cmd          命令行启动脚本
src/config.mjs     配置、环境变量、库注册表入口、各库侧车读写
src/library-registry.mjs  一库一目录注册表（根目录对账/幽灵库清理/来源路由）
src/migrate.mjs    旧布局 → 分库布局的一次性迁移
src/chunker.mjs    段落感知切分（正文/标题/句读/朝代纪年规则）
src/chunk-pool.mjs 切分 worker 线程池（切分不阻塞 HTTP 主线程）
src/embed.mjs      向量化（模型档案 + 限额节流 + 超长切分 + OpenAI 兼容客户端 + 本地哈希兜底）
src/chroma-client.mjs     ChromaDB 侧车 HTTP 客户端（重试/超时/错误分类）
src/store.mjs      读写、段落感知切块、检索、排序筛选、库生命周期、事件广播
src/watcher.mjs    watch/ 扫描 worker：可暂停/续跑、增量跳过、ETA、磁盘水位
src/server.mjs     Express 服务：REST + SSE + OpenAI 接口 + MCP
scripts/chroma-service.py  Python/ChromaDB 侧车（一库一目录、单实例、只读路由不建库）
tests/             侧车测试 + 端到端冒烟 + 切分/限流回归
public/index.html  Chrome 控制台（单文件 SPA，hash 路由）
watch/             资料源目录（每个顶层文件夹 = 一个库）
chroma-main/chroma-data/  向量数据（一库一目录 + _cache + registry.json）
data/              设置与笔记（settings.json / notes/ / tutor/）
```

> ⚠️ **已知限制**：全量向量化(13,353 篇 / 5.2GB)在远程 BGE-M3 下约需数天，期间可随时暂停；
> 磁盘水位不足时会自动暂停并提示。
