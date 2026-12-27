#!/usr/bin/env node

import { pathToFileURL } from "node:url";

import { McpServer } from "@modelcontextprotocol/sdk/server/mcp.js";
import { StdioServerTransport } from "@modelcontextprotocol/sdk/server/stdio.js";
import * as z from "zod/v4";

import { createGuandataClient } from "./guandata-client.mjs";

const SERVER_NAME = "jet-bi-readonly";
const SERVER_VERSION = "0.2.1";
const READ_ONLY_ANNOTATIONS = Object.freeze({
  readOnlyHint: true,
  destructiveHint: false,
  idempotentHint: true,
  openWorldHint: true,
});

function compactObject(entries) {
  return Object.fromEntries(entries.filter(([, value]) => value !== undefined));
}

function pageSummary(page) {
  return compactObject([
    ["pgId", page?.pgId],
    ["name", page?.name],
    ["pgType", page?.pgType],
    ["description", page?.description],
    ["parentDirId", page?.parentDirId],
    ["ctime", page?.ctime],
    ["isDel", page?.isDel],
  ]);
}

function cardSummary(card) {
  return compactObject([
    ["cdId", card?.cdId],
    ["name", card?.name],
    ["cdType", card?.cdType],
    ["chartType", card?.chartType],
    ["dsId", card?.dsId],
  ]);
}

function datasetSummary(dataset) {
  return compactObject([
    ["dsId", dataset?.dsId],
    ["name", dataset?.name],
    ["displayType", dataset?.displayType],
    ["description", dataset?.description],
    ["parentDirId", dataset?.parentDirId],
    ["rowCount", dataset?.rowCount],
    ["colCount", dataset?.colCount],
    ["status", dataset?.status],
    ["ctime", dataset?.ctime],
    ["utime", dataset?.utime],
    ["cardCount", dataset?.cardCount],
  ]);
}

function pageDetail(page) {
  return compactObject([
    ["pgId", page?.pgId],
    ["name", page?.name],
    ["pgType", page?.pgType],
    ["description", page?.description],
    ["parentDirId", page?.parentDirId],
    ["ctime", page?.ctime],
    ["utime", page?.utime],
    ["cards", Array.isArray(page?.cards) ? page.cards.map(cardSummary) : []],
    [
      "datasets",
      Array.isArray(page?.dsInfos) ? page.dsInfos.map(datasetSummary) : [],
    ],
  ]);
}

function toolResult(structuredContent) {
  return {
    content: [
      {
        type: "text",
        text: JSON.stringify(structuredContent, null, 2),
      },
    ],
    structuredContent,
  };
}

export function createJetBiServer({ client = createGuandataClient() } = {}) {
  const server = new McpServer({
    name: SERVER_NAME,
    version: SERVER_VERSION,
  });

  server.registerTool(
    "search_pages",
    {
      title: "搜索观远 BI 页面",
      description: "按名称搜索观远 BI 页面，仅返回只读页面元数据。",
      inputSchema: {
        query: z.string().trim().min(1).max(100).describe("页面名称关键词"),
        offset: z.number().int().min(0).max(1_000_000).default(0),
        limit: z.number().int().min(1).max(50).default(20),
      },
      annotations: READ_ONLY_ANNOTATIONS,
    },
    async ({ query, offset, limit }) => {
      const result = await client.searchPages({ query, offset, limit });
      return toolResult({
        total: result.total,
        offset,
        limit,
        pages: result.list.map(pageSummary),
      });
    },
  );

  server.registerTool(
    "get_page",
    {
      title: "读取观远 BI 页面详情",
      description: "读取指定页面及其卡片、关联数据集的安全只读元数据。",
      inputSchema: {
        pageId: z
          .string()
          .regex(/^[A-Za-z0-9_-]{1,128}$/u)
          .describe("观远 BI 页面 ID"),
      },
      annotations: READ_ONLY_ANNOTATIONS,
    },
    async ({ pageId }) => {
      const result = await client.getPage({ pageId });
      return toolResult(pageDetail(result));
    },
  );

  server.registerTool(
    "search_datasets",
    {
      title: "搜索观远 BI 数据集",
      description:
        "读取观远 BI 数据集清单，在本地按名称或 ID 过滤，仅返回安全只读元数据。",
      inputSchema: {
        query: z.string().max(100).default("").describe("数据集名称或 ID 关键词"),
        limit: z.number().int().min(1).max(100).default(20),
      },
      annotations: READ_ONLY_ANNOTATIONS,
    },
    async ({ query, limit }) => {
      const result = await client.searchDatasets({ query, limit });
      return toolResult({
        total: result.total,
        limit,
        datasets: result.list.map(datasetSummary),
      });
    },
  );

  return server;
}

export async function main() {
  const server = createJetBiServer();
  const transport = new StdioServerTransport(process.stdin, process.stdout, {
    maxBufferSize: 1024 * 1024,
  });
  await server.connect(transport);
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main().catch((error) => {
    const message = error instanceof Error ? error.message : "未知启动错误";
    process.stderr.write(`jet-bi MCP 启动失败：${message}\n`);
    process.exitCode = 1;
  });
}
