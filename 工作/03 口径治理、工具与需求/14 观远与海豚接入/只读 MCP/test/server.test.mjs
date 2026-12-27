import assert from "node:assert/strict";
import test from "node:test";

import { Client } from "@modelcontextprotocol/sdk/client/index.js";
import { InMemoryTransport } from "@modelcontextprotocol/sdk/inMemory.js";

import { createJetBiServer } from "../src/server.mjs";

async function createTestConnection(t, guandataClient) {
  const server = createJetBiServer({ client: guandataClient });
  const client = new Client({ name: "jet-bi-test", version: "0.2.0" });
  const [clientTransport, serverTransport] = InMemoryTransport.createLinkedPair();

  await server.connect(serverTransport);
  await client.connect(clientTransport);

  t.after(async () => {
    await Promise.allSettled([client.close(), server.close()]);
  });

  return client;
}

test("MCP 只公布三个只读工具", async (t) => {
  const guandataClient = {
    searchPages: async () => ({ total: 0, list: [] }),
    getPage: async () => ({}),
    searchDatasets: async () => ({ total: 0, list: [] }),
  };
  const client = await createTestConnection(t, guandataClient);

  const { tools } = await client.listTools();
  assert.deepEqual(
    tools.map((tool) => tool.name).sort(),
    ["get_page", "search_datasets", "search_pages"],
  );

  for (const tool of tools) {
    assert.equal(tool.annotations?.readOnlyHint, true);
    assert.equal(tool.annotations?.destructiveHint, false);
    assert.equal(tool.annotations?.idempotentHint, true);
    assert.equal(tool.annotations?.openWorldHint, true);
  }
});

test("search_pages 应用默认分页并裁剪页面字段", async (t) => {
  let receivedArguments;
  const guandataClient = {
    searchPages: async (args) => {
      receivedArguments = args;
      return {
        total: 1,
        list: [
          {
            pgId: "page1",
            name: "经营看板",
            pgType: "PAGE",
            uId: "must-not-leak",
            settings: { secret: true },
          },
        ],
      };
    },
    getPage: async () => ({}),
    searchDatasets: async () => ({ total: 0, list: [] }),
  };
  const client = await createTestConnection(t, guandataClient);

  const result = await client.callTool({
    name: "search_pages",
    arguments: { query: "经营" },
  });

  assert.deepEqual(receivedArguments, {
    query: "经营",
    offset: 0,
    limit: 20,
  });
  assert.deepEqual(result.structuredContent, {
    total: 1,
    offset: 0,
    limit: 20,
    pages: [{ pgId: "page1", name: "经营看板", pgType: "PAGE" }],
  });
  assert.equal("uId" in result.structuredContent.pages[0], false);
  assert.equal("settings" in result.structuredContent.pages[0], false);
});

test("get_page 只返回允许的页面、卡片和数据集元数据", async (t) => {
  const guandataClient = {
    searchPages: async () => ({ total: 0, list: [] }),
    getPage: async () => ({
      pgId: "page1",
      name: "经营看板",
      pgType: "PAGE",
      settings: { secret: true },
      cards: [
        {
          cdId: "card1",
          name: "核心指标",
          cdType: "CHART",
          chartType: "BASIC_COLUMN",
          config: { query: "select secret" },
        },
      ],
      dsInfos: [
        {
          dsId: "ds1",
          name: "经营数据",
          displayType: "MYSQL",
          config: { password: "must-not-leak" },
          uId: "must-not-leak",
        },
      ],
    }),
    searchDatasets: async () => ({ total: 0, list: [] }),
  };
  const client = await createTestConnection(t, guandataClient);

  const result = await client.callTool({
    name: "get_page",
    arguments: { pageId: "page1" },
  });

  const output = result.structuredContent;
  assert.equal(output.pgId, "page1");
  assert.equal("settings" in output, false);
  assert.deepEqual(output.cards, [
    {
      cdId: "card1",
      name: "核心指标",
      cdType: "CHART",
      chartType: "BASIC_COLUMN",
    },
  ]);
  assert.deepEqual(output.datasets, [
    { dsId: "ds1", name: "经营数据", displayType: "MYSQL" },
  ]);
  assert.equal(result.content[0].text.includes("select secret"), false);
  assert.equal(result.content[0].text.includes("must-not-leak"), false);
});

test("search_datasets 裁剪敏感配置", async (t) => {
  const guandataClient = {
    searchPages: async () => ({ total: 0, list: [] }),
    getPage: async () => ({}),
    searchDatasets: async () => ({
      total: 1,
      list: [
        {
          dsId: "ds1",
          name: "Loan Daily",
          status: "FINISHED",
          rowCount: 100,
          config: { query: "select private_data" },
          uId: "must-not-leak",
        },
      ],
    }),
  };
  const client = await createTestConnection(t, guandataClient);

  const result = await client.callTool({
    name: "search_datasets",
    arguments: { query: "loan", limit: 10 },
  });

  assert.deepEqual(result.structuredContent, {
    total: 1,
    limit: 10,
    datasets: [
      {
        dsId: "ds1",
        name: "Loan Daily",
        rowCount: 100,
        status: "FINISHED",
      },
    ],
  });
  assert.equal(result.content[0].text.includes("private_data"), false);
  assert.equal(result.content[0].text.includes("must-not-leak"), false);
});

test("MCP 参数校验在调用客户端前拒绝非法页面 ID", async (t) => {
  let getPageCalled = false;
  const guandataClient = {
    searchPages: async () => ({ total: 0, list: [] }),
    getPage: async () => {
      getPageCalled = true;
      return {};
    },
    searchDatasets: async () => ({ total: 0, list: [] }),
  };
  const client = await createTestConnection(t, guandataClient);

  const result = await client.callTool({
    name: "get_page",
    arguments: { pageId: "../admin" },
  });

  assert.equal(result.isError, true);
  assert.equal(getPageCalled, false);
});
