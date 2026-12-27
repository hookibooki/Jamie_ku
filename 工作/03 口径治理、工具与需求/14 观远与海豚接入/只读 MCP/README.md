# Guandata BI Metadata MCP Server

JetCredit 的观远 BI 元数据 MCP 服务。它把观远 BI 8.2.0 Public API 的受控只读能力转换为标准 MCP 工具，仅读取页面和数据集元数据。

## 首版工具范围

- `search_pages`：按页面名称分页搜索。
- `get_page`：读取指定页面、卡片和关联数据集元数据。
- `search_datasets`：读取数据集清单后在本地过滤并限量返回。

## 只读边界

- 只允许调用经过白名单约束的只读 Public API。
- 不提供任意 URL、HTTP 方法或 API 路径透传。
- 不提供创建、修改、删除、刷新、发布或权限变更能力。
- 不提供需要个人 `X-Auth-Token` 的卡片数据和数据集明细查询。

## 部署形态

插件默认连接公司统一部署的 Streamable HTTP MCP，不再在每位用户电脑启动 Node.js。服务端继续复用同一套工具、白名单和数据裁剪逻辑；`dist/server.mjs` 仅保留为开发和应急排查时的 stdio 入口。

```text
Claude / Agent
      │  HTTPS MCP
      ▼
jet-bi HTTP 服务
      │  企业应用 Token
      ▼
观远企业 Public API
```

客户端 `.mcp.json` 读取以下由企业管理员统一下发的环境变量：

- `JET_BI_MCP_URL`：部署后的 HTTPS MCP 地址，例如 `https://jet-bi-mcp.company.internal/mcp`。
- `JET_BI_MCP_ACCESS_TOKEN`：访问 MCP Web 服务的令牌，不是观远应用 Token。

普通用户不需要安装 Node.js、npm 依赖或 Docker，也不接触观远 Token。要实现打开对话框即可使用，应通过 Claude Code Managed MCP、企业启动器或设备管理工具统一配置上述连接信息。

## 服务端配置

HTTP 服务仅从服务器环境变量读取配置：

- `GUANDATA_BASE_URL`：观远 BI 根地址。
- `GUANDATA_APP_TOKEN`：观远应用 Token。
- `JET_BI_MCP_BEARER_TOKEN`：MCP Web 服务访问令牌，至少 24 个字符；应与客户端访问令牌一致。
- `JET_BI_ALLOWED_HOSTS`：允许的 HTTP Host 白名单，生产环境必须包含正式域名；服务会始终保留 `localhost` 和 `127.0.0.1` 供健康检查使用。
- `JET_BI_HTTP_HOST`：监听地址，默认 `0.0.0.0`。
- `JET_BI_HTTP_PORT`：监听端口，默认 `5008`。

Token 不得写入仓库、Docker 镜像、日志或 MCP 响应。生产环境应使用 Secret 管理系统，并在服务前配置 HTTPS、企业 SSO 或 mTLS。应用自身仍强制校验 Bearer Token，不能只依赖“在内网”。

## Docker 部署

以下操作只由服务管理员执行一次，不需要普通用户执行：

```bash
cd plugins/jet-bi/servers/guandata-bi-metadata-mcp
cp .env.example .env
# 在 .env 中填写真实域名和两个服务端 Secret
docker compose up -d --build
```

- MCP 地址：`http://<server>:5008/mcp`，生产环境应由网关映射为 HTTPS。
- 健康检查：`http://<server>:5008/healthz`。
- 本地状态卷：`jet-bi-usage`。
- 企业客户端连接配置位于插件根目录 `../../.mcp.json`。

`.env` 已被 Docker 构建上下文排除，不应提交到 Git。

## 调用量日志、限流与预算保护

服务会在每次观远 BI 请求前执行集中治理检查，并默认启用以下保护：

| 配置 | 默认值 | 说明 |
|---|---:|---|
| `JET_BI_RATE_LIMIT_PER_MINUTE` | `30` | 服务实例最近 60 秒允许发起的请求数；失败请求也占用该窗口 |
| `JET_BI_DAILY_CALL_LIMIT` | `200` | 服务实例按 UTC 自然日允许的成功调用数 |
| `JET_BI_BUDGET_CNY` | `0` | 人民币预算上限；当前免费直连场景不启用，未来若产生单次费用时再配置 |
| `JET_BI_CALL_PRICE_CNY` | `0` | 自建 MCP 直连企业 Public API 的当前单次费用 |
| `JET_BI_USAGE_DIR` | `~/.jet-bi/usage` | 服务端状态和 JSONL 日志目录；容器中默认 `/var/lib/jet-bi/usage` |

日志文件为 `calls.jsonl`，状态文件为 `state.json`。日志只记录时间、固定调用类型、成功/失败/阻断结果、成功次数和估算费用；不记录 Token、搜索词、页面 ID、数据集 ID、请求体或返回内容。状态或日志无法读写时默认停止调用，以免绕过治理保护。

单实例部署时，日志和计数已经由所有用户共享。若未来运行多个容器副本，文件状态不能提供严格的跨实例总量控制，应在下一阶段换成 Redis 或数据库。当前直连 API 不产生按次费用，因此主要依靠每分钟限流和每日调用上限控制资源使用。

## 当前计费确认与产品边界

以下信息为**截至 2026-09-03（北京时间）的当前确认结果**，信息来源为数仓组与观远工作人员的沟通确认；不代表永久政策，也不替代双方合同或后续书面通知：

- 本插件使用企业应用 Token，由自建 `jet-bi-readonly` MCP 直接调用观远企业 Public API，不经过观远官方 `guancli` 或 `guan-mcp` 封装层。
- 上述企业 Public API 直连方式当前不按调用次数收费，因此默认 `JET_BI_CALL_PRICE_CNY=0`。
- 先前沟通材料中的 0.05 元/次、最小增购 1 万元/20 万次，是观远官方 CLI/MCP 产品的调用次数口径，不适用于本插件当前的 Public API 直连链路。
- “不收费”指当前不另外收取按次调用费，不表示没有鉴权、权限范围、平台限流或合同约束。

如观远后续调整企业 API 政策，应由负责人重新确认书面口径，并同步设置 `JET_BI_CALL_PRICE_CNY` 和 `JET_BI_BUDGET_CNY`；当单次费用大于 0 时，累计预算保护会自动生效。

## 轻量查询 Skill

插件根目录的 `../../skills/jet-bi-readonly/SKILL.md` 负责把自然语言需求路由到三个只读 MCP 工具，并约束 Agent 尽量一次调用完成、只返回用户需要的字段、触发治理保护后不自动重试。Skill 不新增接口权限；真正的网络访问、白名单、日志与预算控制仍由 MCP 服务执行。

## 与海豚调度协作

`jet-bi` 可以和已有的海豚调度 MCP 同时连接到同一个 Agent，由 Agent 在一次对话中分别调用两个 MCP。例如先查询海豚调度上游实例状态，再查观远数据集或页面元数据。当前提交不猜测海豚调度的地址、版本、认证方式或写权限，也不新增高风险的“任意 API 转发”工具；如后续合并为统一网关，应先提供海豚调度的固定 API 清单和权限边界。
