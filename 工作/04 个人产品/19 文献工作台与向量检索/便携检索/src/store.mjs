// ============================================================================
// zvec-live 向量数据库底层 — ChromaDB(经 scripts/chroma-service.py 桥接)
// ----------------------------------------------------------------------------
// 一库一目录:每个 watch/ 顶层根文件夹(或手动库)对应一个独立的 ChromaDB 持久化目录
//   chroma-main/chroma-data/<库>/chroma.sqlite3
// 库内集合名固定为 main(侧车内部概念),对外只用「库 ID」寻址。
//
// 对外 API(server.mjs / watcher.mjs / MCP / 前端):
//   库:     initStore/activeCollection/isCollectionOpen/listCollections/useCollection/
//           createCollection/dropCollection/closeCollection/ensureMultiCollections/dbHealthy
//   写入:   ingestDocuments/saveFileText/reembedSource/deleteBySource/deleteDocs
//   检索:   search/hybridSearch/searchByVector/unifiedSearch/unifiedCrossSearch/
//           fetchDocs/getFileText/listDocs/listFiles/getChunkContext/searchWithContext
//   其它:   stats/unifiedStats/optimize/startIdleReaper/events/emitChange/emitProgress
//
// 关键稳定性设计:
//   ① 父级(段落/论证单元)不落侧车 —— 由同 parentId 的子块按 chunkIndex 拼回,
//      消灭了原来 247MB 的 data/parents.json(每次入库全量重写 → 堆爆/卡死)。
//   ② 文件清单来自每库 files.json(入库时增量维护),不再每次请求全量拉取集合元数据。
//   ③ 跳过规则 = 内容指纹一致【且】该来源确实在本库 files.json 里 → 库被删/重建后自动补灌。
// ============================================================================
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { embeddingSnapshot, indexingSignature } from './index-profile.mjs';
import { pendingPublications, preparePublication, recoverPublication } from './source-transactions.mjs';
import { EventEmitter } from 'node:events';
import {
  config, libraryDir, libraryFile, ensureDirs,
  readManifest, setManifestFile, removeManifestFile, resetManifest,
  readFileIndex, setIndexedFile, removeIndexedFile, isIndexed,
  readFileMetaAll, getFileMeta, setFileMeta,
  readVectorStatusAll, setVectorStatus,
  readAcademicTags, getAcademicTag,
  readTextHead,
  flushAllSidecars,flushMetadata,
} from './config.mjs';
import {
  ensureLibraries, listLibraries as registryList, libraryRecord, directoryFor,
  registerManualLibrary, unregisterLibrary, libraryForSource, canonicalLibraryId, resetLibraryIndex,
} from './library-registry.mjs';
import { embedTexts } from './embed.mjs';
import { searchSidecar } from './searchsidecar.mjs';
import { matchesSearch } from './search-text.mjs';
import { readUtf8Page } from './read-page.mjs';
import { freshTextFiles, searchDocuments,documentMatcher } from './fulltext.mjs';
import {textTask,scheduleTextIndex} from './text-service.mjs';
import {waitForMemoryBudget} from './resource-budget.mjs';
import {fileSignature} from './source-reader.mjs';
import {queryGate,mapBounded,fileGate} from './task-gate.mjs';
import {legacyPieces,legacyEvidence} from './legacy-source.mjs';
import {recordWatchProgress} from './vector-progress.mjs';
const QUERY_SLOT=Symbol('query-slot');
import { refinedChunkText, disciplineOfSource } from './chunker.mjs';
import { chunkTextAsync, shutdownChunkPool } from './chunk-pool.mjs';
import { academicChunkText } from './academic-chunk.mjs';
import { watchCatalog, diskSearch } from './disksearch.mjs';
import * as chroma from './chroma-client.mjs';
import { checkpointBackup } from '../scripts/checkpoint-backup.mjs';

const LF = String.fromCharCode(10);
const CR = String.fromCharCode(13);

export const events = new EventEmitter();
export const MAX_TOPK = 500;

// 侧车故障降级标记 / 单库错误(库管理里显示"异常,可重建")
const libraryErrors = new Map();
export function libraryError(id) { return libraryErrors.get(String(id)) || null; }
export function clearLibraryError(id) { libraryErrors.delete(String(id)); }

function isHnswError(err) {
  const msg = String(err && err.message ? err.message : err);
  return /hnsw|backfill|compactor|corrupt|segment/i.test(msg);
}

// 索引类错误(读或写)统一上报:任何地方(检索/统计/健康探测/入库)撞到
// "Error loading hnsw index" 之类,都通知一次,交给 watcher 判断是否要重建该库。
// 用回调而不是直接 import,避免 store ↔ watcher 循环依赖。
let hnswErrorHook = null;
export function setHnswErrorHook(fn) { hnswErrorHook = fn; }
export function hasHnswErrorHook() { return typeof hnswErrorHook === 'function'; }

// 其它模块(路由/工具)撞到索引错误时用它登记,行为与内部登记一致
export function reportLibraryError(id, err) { noteLibraryError(id, err); }

function noteLibraryError(id, err) {
  if (!id) return;
  const msg = String(err && err.message ? err.message : err).slice(0, 300);
  libraryErrors.set(String(id), { error: msg, at: new Date().toISOString() });
  if (hnswErrorHook) { try { hnswErrorHook(String(id), err); } catch (e) { void e; } }
}

// ---------------------------------------------------------------- 基础工具

export function sha1(value) {
  return crypto.createHash('sha1').update(String(value)).digest('hex').slice(0, 16);
}

export function normalizeText(text) {
  const src = String(text).split(CR + LF).join(LF).split(CR).join(LF);
  let out = '';
  let i = 0;
  while (i < src.length) {
    const ch = src.charAt(i);
    if (ch !== '<') { out += ch; i += 1; continue; }
    const close = src.indexOf('>', i);
    if (close === -1) { out += ch; i += 1; continue; }
    const tag = src.slice(i + 1, close).toLowerCase();
    if (tag.indexOf('td') === 0 || tag.indexOf('/td') === 0 || tag.indexOf('th') === 0 || tag.indexOf('/th') === 0 || tag.indexOf('tr') === 0 || tag.indexOf('/tr') === 0) out += ' | ';
    else if (tag.indexOf('table') === 0 || tag.indexOf('/table') === 0 || tag.indexOf('p') === 0 || tag.indexOf('/p') === 0 || tag.indexOf('div') === 0 || tag.indexOf('/div') === 0 || tag.indexOf('br') === 0 || tag.indexOf('h') === 0) out += LF + LF;
    else out += ' ';
    i = close + 1;
  }
  out = out.split('&nbsp;').join(' ').split('&amp;').join('&').split('&quot;').join(' ');
  let clean = '';
  let space = false;
  let breaks = 0;
  for (let j = 0; j < out.length; j += 1) {
    const c = out.charAt(j);
    if (c === ' ' || c === String.fromCharCode(9)) { if (!space) { clean += ' '; space = true; } breaks = 0; }
    else if (c === LF) { space = false; if (breaks < 2) { clean += LF; breaks += 1; } }
    else { clean += c; space = false; breaks = 0; }
  }
  return clean.trim();
}

export function chunkText(text, size, overlap) {
  const clean = normalizeText(text);
  if (!clean) return [];
  const sz = Math.max(200, Number(size) || 7000);
  const ov = Math.max(0, Math.min(Number(overlap) || 0, sz - 1)); // 防御 overlap ≥ size
  if (clean.length <= sz) {
    const h = clean.match(/^#{1,6}\s+(.+)$/m);
    return [{ text: clean, heading: h ? h[1].trim() : '' }];
  }
  const pieces = [];
  let buf = '';
  let heading = '';
  const flush = () => { if (buf.trim()) pieces.push({ text: buf.trim(), heading }); buf = ''; };
  const carry = () => {
    const last = pieces.length ? pieces[pieces.length - 1].text : '';
    const tail = last.slice(-ov);
    buf = tail ? tail + LF : '';
  };
  const addSentence = (sentence) => {
    if (sentence.length > sz) {
      flush();
      for (let k = 0; k < sentence.length; k += sz) {
        pieces.push({ text: sentence.slice(k, k + sz), heading });
      }
      carry();
      return;
    }
    if (!buf) { buf = sentence; return; }
    if (buf.length + sentence.length + 1 <= sz) { buf += sentence; return; }
    flush();
    carry();
    buf = sentence;
  };
  const paras = clean.split(/\n{2,}/);
  const PARA_FLUSH = Math.floor(sz * 0.5);
  for (const para of paras) {
    let paraText = '';
    for (const line of para.split(/\n+/)) {
      const trimmed = line.trim();
      if (!trimmed) continue;
      const h = trimmed.match(/^#{1,6}\s+(.+)$/);
      if (h) { flush(); heading = h[1].trim(); continue; }
      paraText += (paraText ? LF : '') + trimmed;
    }
    if (!paraText) continue;
    for (const sentence of paraText.split(/(?<=[。！？?!])/)) {
      if (!sentence.trim()) continue;
      addSentence(sentence.trim());
    }
    if (buf.length >= PARA_FLUSH) flush();
  }
  flush();
  return pieces;
}

// ---------------------------------------------------------------- 库(每库一个数据库目录)

let active = null;

// 库 → 统计视图(库管理表格直接用这个)
//
// 为什么要缓存块数:侧车是 Python 单进程,全量向量化时它长期在写 HNSW/sqlite,
// "库管理"每次都要问它 12 个库的计数就会被拖到 1 秒以上(实测 1.2s)。
// 这里做 stale-while-revalidate:首次取一次(阻塞),之后 10 秒内直接给缓存,
// 过期了先给旧值再后台刷新 —— 界面永远秒开,数据最多滞后一次刷新。
// 入库时按块数增量修正缓存,所以扫描过程中看到的数字仍然是跟着涨的。
const countsCache = { at: 0, counts: null, inflight: null, ttlMs: 10000 };

async function fetchCounts(ids) {
  const r = (await chroma.counts(ids)).counts || {};
  // 计数成功 = 该库读得动,顺手清掉之前登记的"索引异常"(否则界面会一直挂着红标)
  for (const id of ids) if (r[id] !== undefined && r[id] !== null) clearLibraryError(id);
  countsCache.counts = r;
  countsCache.at = Date.now();
  return r;
}

function refreshCounts(ids) {
  if (countsCache.inflight) return countsCache.inflight;
  countsCache.inflight = fetchCounts(ids)
    .catch((err) => { void err; return countsCache.counts || {}; })
    .finally(() => { countsCache.inflight = null; });
  return countsCache.inflight;
}

export function bumpLibraryCount(library, chunks) {
  if (!library || !Number.isFinite(Number(chunks))) return;
  if (!countsCache.counts || countsCache.counts[library] === undefined || countsCache.counts[library] === null) return;
  countsCache.counts[library] = Number(countsCache.counts[library]) + Number(chunks);
}

export function invalidateLibraryCounts() {
  countsCache.counts = null;
  countsCache.at = 0;
}

export async function listCollections() {
  const regs = registryList();
  // UI discovery must never wait for a sidecar that is busy indexing.
  const counts = countsCache.counts;
  const catalog = watchCatalog();
  const pendingByRoot = new Map();
  for (const f of catalog) {
    const seg = String(f.rel || '').split('/')[0] || '';
    if (!seg) continue;
    pendingByRoot.set(seg, (pendingByRoot.get(seg) || 0) + 1);
  }
  const items = regs.map((r) => {
    let idx={},metadataError=null;try{idx=readFileIndex(r.id).files || {};}catch(err){metadataError=String(err.message);}
    const idxList = Object.values(idx);
    const fileCount = idxList.length;
    const localChunks = idxList.reduce((s, f) => s + Number((f && f.chunks) || 0), 0);
    const known = Date.now() - countsCache.at <= countsCache.ttlMs && counts && counts[r.id] !== undefined && counts[r.id] !== null;
    const total = r.kind === 'file' && r.watchBound ? 1 : r.kind === 'root' && r.rootFolder ? (pendingByRoot.get(r.rootFolder) || 0) : fileCount;
    const err = metadataError?{error:metadataError}:libraryError(r.id);
    return {
      id: r.id,
      name: r.id,
      label: r.label || r.id,
      kind: r.kind,
      rootFolder: r.rootFolder || null,
      dimension: Number(r.dimension || config.embed.dimension) || config.embed.dimension,
      count: known ? Number(counts[r.id]) : localChunks,
      fileCount,
      watchFiles: total,
      pendingFiles: Math.max(0, total - fileCount),
      // 计数暂时读不到(侧车在写索引)时用本库 files.json 累加的块数,并标注是估算值
      countEstimated: !known,metadataUnavailable:Boolean(metadataError),
      dbPath: libraryDir(r.id),
      open: true,
      offline: Boolean(r.offline),
      status: err ? 'error' : (r.offline ? 'offline' : 'ok'),
      error: err ? err.error : null,
      active: r.id === active,
    };
  });
  items.sort((a, b) => (a.kind === b.kind ? a.id.localeCompare(b.id) : (a.kind === 'root' ? -1 : 1)));
  return items;
}

export function activeCollection() { return active; }
export function isCollectionOpen() { return true; } // ChromaDB 常驻可用,无需 open/close

export async function useCollection(name) {
  const safe = canonicalLibraryId(String(name || '').trim());
  if (!safe) throw new Error('库名称必填');
  const rec = libraryRecord(safe);
  if (!rec) throw new Error('库不存在:' + safe);
  const info = await chroma.createLibrary(safe, Number(rec.dimension || config.embed.dimension));
  active = safe;
  clearLibraryError(safe);
  emitChange({ type: 'library-opened', library: safe, collection: safe, opened: safe });
  return { collection: safe, library: safe, active: safe, open: true, count: info.count };
}

export async function createCollection(name, options) {
  const safe = canonicalLibraryId(String(name || '').trim());
  if (deletingLibraries.has(safe)) throw new Error('库正在删除，请稍后重试');
  const dimension = Number((options && options.dimension) || config.embed.dimension) || config.embed.dimension;
  const rec = registerManualLibrary(safe, { dimension });
  const info = await chroma.createLibrary(rec.id, dimension);
  active = rec.id;
  invalidateLibraryCounts();
  emitChange({ type: 'create-collection', library: rec.id, collection: rec.id });
  return { collection: rec.id, library: rec.id, active: rec.id, open: true, count: info.count, info, created: rec.id };
}

export async function dropCollection(name, options) {
  const id = canonicalLibraryId(String(name || '').trim());
  if (deletingLibraries.has(id)) throw new Error('库正在删除');
  if (!libraryRecord(id)) throw new Error('库不存在:' + id);
  deletingLibraries.add(id);
  try {
    if (snapshotBarriers.has(id)) await snapshotBarriers.get(id);
    await Promise.allSettled([...sourceWrites].filter(([key]) => key.startsWith(id + '\0')).map(([, task]) => task));
    return await dropCollectionLocked(id, options);
  } finally { deletingLibraries.delete(id); }
}
async function dropCollectionLocked(name, options) {
  const safe = canonicalLibraryId(String(name || '').trim());
  const rec = libraryRecord(safe);
  const sources = Object.keys(readFileIndex(safe).files);
  const info = await chroma.dropLibrary(safe);
  if (!options?.purge) { resetLibraryIndex(safe, { mode: 'rebuild' }); flushAllSidecars(); }
  if (options && options.purge) {
    try { fs.rmSync(directoryFor(safe), { recursive: true, force: true }); } catch (err) { void err; }
  }
  unregisterLibrary(safe, { tombstone: true, purge: Boolean(options?.purge), sources });
  clearLibraryError(safe);
  invalidateLibraryCounts();
  if (active === safe) active = null;
  emitChange({ type: 'drop-collection', library: safe, collection: safe });
  return { dropped: safe, active, purged: Boolean(options && options.purge), kind: rec ? rec.kind : null };
}

export function closeCollection(name) {
  // 释放某库内存(client.close());下次使用自动重开。
  const safe = canonicalLibraryId(String(name || '').trim());
  if (!safe) return Promise.resolve({ ok: true });
  return chroma.unloadLibrary(safe).then(() => ({ ok: true, closed: safe })).catch(() => ({ ok: true }));
}

export function initStore() {
  // 分库模式没有"唯一的当前库":当前库只是 UI 上的选择,库集合来自 watch/ 顶层目录。
  // 仅当配置里写的库确实已注册时才把它设为当前库(不再凭空造库)。
  const preferred = config.defaultCollection ? canonicalLibraryId(config.defaultCollection) : '';
  active = preferred && libraryRecord(preferred) ? preferred : null;
  return active ? { name: active } : null;
}

export function closeStore() {
  flushAllSidecars();
  shutdownChunkPool().catch((err) => void err);
  return Promise.resolve({ ok: true });
}

// 启动对账:扫描 watch/ 顶层目录 → 自动建库(一库一目录),预建侧车文件与空库文件。
export async function ensureMultiCollections() {
  ensureDirs();
  const r = ensureLibraries();
  const ready = [];
  for (const rec of registryList()) {
    try {
      await chroma.createLibrary(rec.id, Number(rec.dimension || config.embed.dimension));
      ready.push(rec.id);
    } catch (err) {
      noteLibraryError(rec.id, err);
    }
  }
  return { ok: true, mode: config.multiCollection ? 'multi' : 'single', created: r.created, ready, offline: r.offline };
}

// 数据库健康探测:侧车可用性 + 各库可读性。单个库的损坏不影响其它库。
export async function dbHealthy(options) {
  const only = options && options.library ? canonicalLibraryId(String(options.library)) : null;
  try {
    const h = await chroma.health();
    const libs = only ? registryList().filter((r) => r.id === only) : registryList();
    const bad = [];
    for (const rec of libs) {
      try {
        const r = await chroma.dbhealth(rec.id, rec.dimension || config.embed.dimension);
        if (r && r.ok === false) { bad.push({ library: rec.id, corrupt: Boolean(r.corrupt), error: r.error }); noteLibraryError(rec.id, r.error); }
        else clearLibraryError(rec.id);
      } catch (err) {
        if (String(err && err.code) === 'CORRUPT') bad.push({ library: rec.id, corrupt: true, error: String(err.message || err) });
      }
    }
    return { ok: bad.length === 0, corrupt: bad.some((b) => b.corrupt), libraries: libs.length, bad, sidecar: h };
  } catch (err) {
    const msg = String(err && err.message ? err.message : err);
    const corrupt = /hnsw|backfill|compactor|segment reader/i.test(msg);
    const sidecarDown = String(err && err.code) === 'SIDECAR_DOWN';
    // 侧车还没起来/断线时不能报 ok:true —— 否则启动日志会写"数据库健康(undefined 个库)"。
    return { ok: false, corrupt, error: msg, sidecarDown, libraries: 0, bad: [] };
  }
}

// ---------------------------------------------------------------- 统计

function embedInfo() {
  return {
    embedModel: config.embed.baseUrl ? config.embed.model : 'local-hash-fallback',
    embedMode: config.embed.baseUrl ? 'remote' : 'local',
    ioBackend: 'chromadb',
  };
}

export async function stats(name) {
  const safe = name && String(name) !== 'all' ? canonicalLibraryId(String(name).trim()) : active;
  const catalogs = registryList();
  if (!safe) {
    // 分库模式且未选择库:给出全局汇总,不触发侧车报错
    const ids = catalogs.map((c) => c.id);
    let counts = countsCache.counts;
    try {
      if (!counts) counts = await fetchCounts(ids);
      else if (Date.now() - countsCache.at > countsCache.ttlMs) refreshCounts(ids);
    } catch (err) {
      if (!isHnswError(err) && !/SIDECAR_DOWN|MEMORY_PRESSURE/.test(String(err && err.code))) throw err;
      countsCache.at = Date.now() - countsCache.ttlMs + 2000;
      counts = counts || {};
    }
    let docCount = 0;
    for (const c of catalogs) {
      const known = counts && counts[c.id] !== undefined && counts[c.id] !== null;
      if (known) { docCount += Number(counts[c.id]); continue; }
      const idx = readFileIndex(c.id).files || {};
      docCount += Object.values(idx).reduce((s, f) => s + Number((f && f.chunks) || 0), 0);
    }
    return Object.assign({
      ok: true, collection: null, library: null, active, open: true, dbPath: config.chromaDataDir,
      docCount, countsEstimated: !counts || Object.keys(counts).length === 0,
      indexCompleteness: {}, dimension: config.embed.dimension, collections: catalogs.length,
      libraries: catalogs.length, multi: config.multiCollection, degraded: false,
    }, embedInfo());
  }
  const rec = libraryRecord(safe);
  let s = null;
  let degraded = false;
  try { s = await chroma.stats(safe); } catch (err) {
    if (isHnswError(err)) { degraded = true; noteLibraryError(safe, err); } else if (/SIDECAR_DOWN|MEMORY_PRESSURE/.test(String(err?.code))) { degraded = true; } else throw err;
  }
  const idx = readFileIndex(safe).files || {};
  return Object.assign({
    ok: true,
    collection: safe,
    library: safe,
    label: rec ? rec.label : safe,
    active,
    open: true,
    dbPath: libraryDir(safe),
    rootFolder: rec ? rec.rootFolder : null,
    kind: rec ? rec.kind : 'manual',
    docCount: s ? Number(s.count || 0) : 0,
    fileCount: Object.keys(idx).length,
    indexCompleteness: {},
    dimension: Number((rec && rec.dimension) || (s && Number(s.dimension)) || config.embed.dimension) || config.embed.dimension,
    collections: catalogs.length,
    degraded,
  }, embedInfo());
}

// Read-only UI summary, based on the last published local file manifests.
export async function localStats(name) {
  const items = await listCollections();
  const selected = name === 'all' ? null : (name ? canonicalLibraryId(String(name)) : active);
  const item = selected ? items.find(r => r.id === selected) : null;
  if (selected && !item) throw noLibraryError();
  const scope = item ? [item] : items;
  return { ...embedInfo(), ok: true, collection: selected || null, library: selected || null,
    active, open: true, multi: config.multiCollection, mode: 'multi',
    docCount: scope.reduce((n,r) => n+r.count,0), fileCount: scope.reduce((n,r) => n+r.fileCount,0),
    countsEstimated: scope.some(r => r.countEstimated), dimension: item?.dimension || config.embed.dimension,
    collections: items.length, libraries: items.length, live: items.length,
    items: items.map(r => r.id), dbPath: item?.dbPath || config.chromaDataDir,
    indexCompleteness: {}, degraded: false };
}

export async function unifiedStats() {
  const libs = registryList();
  const ids = libs.map((r) => r.id);
  // 与「库管理」共用同一份计数缓存:侧车在写入时统计接口会被拖慢,
  // 概览页不该因此等一两秒。首次取准,之后 10 秒内直接用缓存 + 后台刷新。
  let counts = countsCache.counts;
  try {
    if (!counts) counts = await fetchCounts(ids);
    else if (Date.now() - countsCache.at > countsCache.ttlMs) refreshCounts(ids);
  } catch (err) {
    if (!isHnswError(err) && !/SIDECAR_DOWN|MEMORY_PRESSURE/.test(String(err && err.code))) throw err;
    countsCache.at = Date.now() - countsCache.ttlMs + 2000;
    counts = counts || {};
  }
  let docCount = 0;
  let fileCount = 0;
  let live = 0;
  for (const rec of libs) {
    const idx = readFileIndex(rec.id).files || {};
    const idxList = Object.values(idx);
    const known = counts && counts[rec.id] !== undefined && counts[rec.id] !== null;
    docCount += known ? Number(counts[rec.id]) : idxList.reduce((s, f) => s + Number((f && f.chunks) || 0), 0);
    fileCount += idxList.length;
    live += 1;
    if (known) clearLibraryError(rec.id);
  }
  return {
    ok: true, mode: 'multi', collections: libs.length, libraries: libs.length, live,
    docCount, fileCount, items: libs.map((r) => r.id),
    countsEstimated: !counts || Object.keys(counts).length === 0,
    collections_detail: libs.map((r) => ({ id: r.id, label: r.label, kind: r.kind, rootFolder: r.rootFolder })),
  };
}

export function optimize() { return Promise.resolve({ ok: true, result: {} }); }
export function startIdleReaper() { return null; }

// ---------------------------------------------------------------- 进度 / 事件

export function emitChange(payload) {
  const lib = payload && (payload.library || payload.collection);
  const event = Object.assign({ at: new Date().toISOString(), library: lib || active, collection: lib || active }, payload);
  events.emit('change', event);
  return event;
}
export function emitProgress(patch) {
  if(patch.origin==='watch'){const snapshot=recordWatchProgress(patch);if(!snapshot)return null;patch={...patch,...snapshot};}
  const total = Number(patch.total || 0);
  const done = Number(patch.done || 0);
  const percent = total > 0 ? Math.max(0, Math.min(100, Math.round((done / total) * 100))) : 0;
  return emitChange(Object.assign({ type: 'progress', percent }, patch));
}
export function folderOf(source) {
  const parts = String(source).split('/');
  parts.pop();
  const dir = parts.join('/').replace(/[/]+$/, '');
  return dir || '(root)';
}

// ---------------------------------------------------------------- 写入

// 来源 → 目标库:显式指定 > 分库按目录路由 > 当前库
export function libraryForSourcePath(source) {
  if (!config.multiCollection && active) return active;
  return config.multiCollection ? libraryForSource(source) : libraryForSource(source) || active || null;
}

// 大文件"读多少才够":入库上限是 maxChunks 块,按每块最大长度估算所需字符数,
// 留 20% 余量。默认(5000 块 × 800 字)≈ 500 万字符,远小于 460MB 文件的近 10 亿字符。
export function headBudgetChars(maxChunks) {
  const perChunk = Math.max(1600, Number(config.chunk.targetMax || 800) + Number(config.chunk.overlap || 0) * 8);
  return Math.max(1 << 20, Math.ceil(Number(maxChunks || 0) * perChunk * 1.2));
}
function maxIngestChars(){return Math.max(1048576,Math.min(16777216,Number(process.env.ZVEC_INGEST_MAX_CHARS)||12000000));}

// 退出前"把当前窗口写完就停":正在写的一批 upsert 必须落完,
// 否则侧车 close() 会和写入撞车,留下半个 HNSW 段 —— 下次启动就是
// "Error loading hnsw index",只能丢索引重建(整库白灌)。
let ingestAbortRequested = false;
let acceptingWrites = true;
let ingestController = new AbortController();
export function requestIngestAbort() {
  ingestAbortRequested = true;
  ingestController.abort(new Error('ingest aborted: 服务正在停止，暂存进度已保留'));
}
export function clearIngestAbort() {
  if (!acceptingWrites) return;
  ingestAbortRequested = false;
  if (ingestController.signal.aborted) ingestController = new AbortController();
}
export function stopWrites() { acceptingWrites = false; requestIngestAbort(); }
export function writeStatus() { return { accepting: acceptingWrites, active: sourceWrites.size, snapshots: snapshotBarriers.size }; }
export async function drainWrites() {
  while (sourceWrites.size || snapshotBarriers.size) await Promise.allSettled([...sourceWrites.values(), ...snapshotBarriers.values()]);
}

const sourceWrites = new Map();
const deletingLibraries = new Set();
const snapshotBarriers = new Map();
export async function checkpointLibrary(library, options = {}) {
  library = canonicalLibraryId(library);
  while (snapshotBarriers.has(library)) await snapshotBarriers.get(library);
  if (deletingLibraries.has(library) || !libraryRecord(library)) return { ok: false, error: '库已删除或正在删除' };
  let release;
  const barrier = new Promise((resolve) => { release = resolve; });
  snapshotBarriers.set(library, barrier);
  try {
    await Promise.allSettled([...sourceWrites].filter(([key]) => key.startsWith(library + '\0')).map(([, task]) => task));
    flushAllSidecars({directory:libraryDir(library)});
    return await checkpointBackup(library, { ...options, coordinated: true });
  } finally { snapshotBarriers.delete(library); release(); }
}
async function withSourceWrite(library, source, action) {
  library = canonicalLibraryId(library);
  if (!acceptingWrites) throw new Error('服务正在停止，不再接受写入');
  while (snapshotBarriers.has(library)) await snapshotBarriers.get(library);
  if (!acceptingWrites) throw new Error('服务正在停止，不再接受写入');
  if (!library || !libraryRecord(library)) throw new Error('库不存在或已删除:' + library);
  if (deletingLibraries.has(library)) throw new Error('库正在删除，请稍后重试');
  const key = library + '\0' + source;
  const previous = sourceWrites.get(key) || Promise.resolve();
  const task = previous.catch(() => {}).then(async () => {
    await recoverPublication(library, source);
    return action();
  });
  sourceWrites.set(key, task);
  try { return await task; }
  finally { if (sourceWrites.get(key) === task) sourceWrites.delete(key); }
}
async function recoverLibraryPublications(library) {
  for (const transaction of pendingPublications(library)) {
    await withSourceWrite(library, transaction.source, () => {});
  }
}
export async function recoverPendingPublications() {
  const failed = [];
  for (const record of registryList()) {
    try { await recoverLibraryPublications(record.id); }
    catch (err) { failed.push({ library: record.id, error: err.message }); }
  }
  return { ok: failed.length === 0, failed };
}
function discardStage(library, file) {
  if (!file || path.dirname(path.resolve(file)) !== path.resolve(libraryDir(library), '_staging')) return;
  for (const target of [file, file + '.source']) { try { fs.unlinkSync(target); } catch {} }
}
export async function ingestDocuments(input, options = {}) {
  const docs = Array.isArray(input) ? input : [input];
  const result = { ok: true, inserted: 0, skipped: 0, failed: 0, totalChunks: 0, completedVectors: 0,
    vectorBytes: 0, truncated: 0, truncatedFiles: 0, limited: false, fileDone: true, libraries: [], ms: 0 };
  for (const doc of docs) {
    const source = String(doc.source || 'inline');
    const library = options.collection || (config.multiCollection ? libraryForSource(source, { allowMissing: true }) : libraryForSourcePath(source));
    const report = await withSourceWrite(library, source, () => ingestOne([doc], { ...options, collection: library }));
    for (const field of ['inserted', 'skipped', 'failed', 'totalChunks', 'completedVectors', 'vectorBytes', 'truncated', 'truncatedFiles', 'ms']) result[field] += report[field] || 0;
    result.fileDone &&= report.fileDone;
    result.limited ||= Boolean(report.limited);
    result.libraries.push(...report.libraries);
  }
  result.libraries = [...new Set(result.libraries)];
  return result;
}

async function ingestOne(input, options) {
  await waitForMemoryBudget({signal:ingestController.signal});
  const docs = Array.isArray(input) ? input : [input];
  const explicitTarget = (options && options.collection) ? canonicalLibraryId(String(options.collection)) : null;
  const origin = (options && options.origin) || 'ingest';
  const jobId = (options && options.jobId !== undefined && options.jobId !== null) ? String(options.jobId) : null;
  const onProgress = (options && typeof options.onProgress === 'function') ? options.onProgress : null;
  const now = Date.now();
  const report = { ok: true, inserted: 0, skipped: 0, failed: 0, totalChunks: 0, completedVectors: 0, vectorBytes: 0, truncated: 0, truncatedFiles: 0, libraries: [], ms: 0, fileDone: false };
  const t0 = Date.now();
  const maxChunks = config.scan.maxChunksPerFile;
  const forceReembed = Boolean(options && options.forceReembed);
  let target = explicitTarget || active || null;
  const touched = new Set();
  let currentDimension=0;
  const tick = (phase, source, extra) => {
    const p = Object.assign({ jobId, origin, phase, done: report.inserted, total: report.totalChunks, source: source || null, library: target, collection: target,dimension:currentDimension,progressUnit:'chunks' }, extra);
    if (onProgress) { try { onProgress(p); } catch (err) { void err; } }
  };
  emitProgress({ jobId, origin, phase: 'start', done: 0, total: 0, library: target, collection: target });
  for (const doc of docs) {
    const source = String(doc.source || 'inline');
    let text = String(doc.text === undefined || doc.text === null ? '' : doc.text);
    if(text.length>maxIngestChars())throw Object.assign(new Error('文本超过单次内存读取预算；请使用 watch 文件导入，原库保留'),{code:'MEMORY_PRESSURE'});
    let headTruncated = false;
    let sourceStatAtRead = null;
    // 只给 filePath 的调用(实时 watcher/扫描)由这里读文件。
    // 大文件只读开头一段:入库本来就有 maxChunks 上限,没必要把 460MB 整份读进内存。
    if (!text && doc.filePath) {
      try {
        const st = fs.statSync(String(doc.filePath));
        sourceStatAtRead = st;
        const budget = Math.min(headBudgetChars(maxChunks),maxIngestChars());
        if (st.size > budget) {
          const head = await textTask({op:'head',file:String(doc.filePath),maxChars:budget},ingestController.signal);
          doc._sourceInfo=head;
          text = head.text;
          headTruncated = head.truncated;
        } else {
          const read=await textTask({op:'head',file:String(doc.filePath),maxChars:Math.max(1,st.size+1)},ingestController.signal);
          text=read.text;doc._sourceInfo=read;
        }
      } catch (err) {
        report.failed += 1;
        emitProgress({ jobId, origin, phase: 'error', done: 0, total: 0, source, library: target, error: '读取失败:' + (err && err.message ? err.message : err) });
        console.error('[store] read failed ' + source + ': ' + (err && err.message ? err.message : err));
        continue;
      }
    }
    if (!explicitTarget) target = (config.multiCollection ? libraryForSource(source, { allowMissing: true }) : libraryForSourcePath(source)) || target;
    if (!target) {
      report.failed += 1;
      emitProgress({ jobId, origin, phase: 'error', done: report.inserted, total: report.totalChunks, source, library: null, error: '没有可用目标库:请先在「库管理」新建库或让来源落在 watch/ 的根文件夹下' });
      continue;
    }
    touched.add(target);
    if (options?.observedSourceStat) sourceStatAtRead = options.observedSourceStat;
    // API edits can override indexed text while the watched source remains unchanged.
    // Keep its observation timestamp so periodic discovery does not undo that edit.
    if (!sourceStatAtRead && libraryRecord(target)?.watchBound) {
      const sourcePath = path.resolve(config.watch.dir, source);
      if (sourcePath.startsWith(path.resolve(config.watch.dir) + path.sep)) {
        try { sourceStatAtRead = fs.statSync(sourcePath); } catch {}
      }
    }
    // 预置向量(MCP zvec_ingest 的 vector 参数):跳过分块与嵌入,整篇当一块。
    const preVector = (Array.isArray(doc.vector) && doc.vector.length) ? doc.vector : null;
    const title = String(doc.title || '');
    const kind = String(doc.kind || 'text');
    const baseId = doc.id ? String(doc.id) : sha1(source + '::' + title).slice(0, 16);
    let textSha1 = sha1(text);
    // 学科:显式 doc.discipline > file-meta 的 discipline > 目录映射
    let discipline = String(doc.discipline || '');
    if (!discipline) {
      const fm = getFileMeta(target, source);
      if (fm && fm.discipline) discipline = String(fm.discipline);
    }
    if (!discipline) discipline = disciplineOfSource(source);
    const snapshot = embeddingSnapshot();
    currentDimension=snapshot.identity.dimension;
    const indexSignature = indexingSignature({ discipline, noChunk: Boolean(doc.noChunk), preVector: Boolean(preVector), title, kind }, snapshot);
    const manifest = readManifest(target).files[source];
    if (!forceReembed && !preVector && manifest?.sha1 === textSha1 &&
        manifest.indexSignature === indexSignature && isIndexed(target, source) &&
        readVectorStatusAll(target)[source]?.status !== 'partial') {
      const limited = Boolean(manifest.limited);
      report.skipped += 1;
      report.fileDone = !limited;
      report.limited = limited;
      if (sourceStatAtRead) setIndexedFile(target, source, { sourceMtime: sourceStatAtRead.mtimeMs, sourceSize: sourceStatAtRead.size });
      setVectorStatus(target, source, { status: limited ? 'limited' : 'ready', stageFile: null,
        chunks: manifest.chunks, chunksDone: manifest.chunks, chunksTotal:limited?null:manifest.chunks,
        plannedChunks:manifest.chunks,totalChunksExact:!limited,chunkLimit:maxChunks,error:'',warning:limited?'部分入库，全文尚未完成；请提高单文件分块上限后重新向量化':'' });
      tick('skip', source, { reason: limited ? 'limited' : 'unchanged', note: limited ? '部分完成：调整分块上限后可继续重建' : '内容和索引配置未变' });
      continue;
    }
    let refined;
    if (doc.noChunk || preVector) {
      refined = { chunks: [{ text, heading: '', chapterPath: [], paragraphId: 'p0', sentenceStart: 0, sentenceEnd: text.length - 1, charStart: 0, charEnd: text.length - 1, parentId: null, boundaryMethod: 'single', overlap: 0, discipline, kind: 'chunk', tokens: text.length }] };
    } else {
      const chunkOpts = {
        source,
        discipline, lengthUnit: config.chunk.lengthUnit, boundaryMode: config.chunk.boundaryMode,
        targetMin: config.chunk.targetMin,
        targetMax: config.chunk.targetMax,
        hardMax: config.chunk.hardMax,
        overlap: config.chunk.overlap,
        goodBoundary: config.chunk.goodBoundary,
        highBoundary: config.chunk.highBoundary,
        parentDocs: config.chunk.parentDocs,
        disciplineRules: config.chunk.disciplineRules,
        semanticScoring: config.chunk.semanticScoring,
      };
      try { refined = await academicChunkText(text, Object.assign({ limit: maxChunks + 1 }, chunkOpts), snapshot, { signal: ingestController.signal }); refined = { chunks: refined }; }
      catch (err) { report.failed++; console.error('[store] 切分失败，原版本保留: ' + err.message); continue; }
      // 自适应兜底:读头截断且切出的块还不够上限 → 把预算翻倍重读重切(通常一次就够,极少走到这里)
      for (let guard = 0; headTruncated && refined.chunks.length < maxChunks && guard < 3; guard += 1) {
        const biggerBudget=Math.min(headBudgetChars(maxChunks)*Math.pow(2,guard+1),maxIngestChars());
        if(biggerBudget<=text.length)break;
        await waitForMemoryBudget({signal:ingestController.signal});
        const bigger = await textTask({op:'head',file:String(doc.filePath),maxChars:biggerBudget},ingestController.signal);
        doc._sourceInfo=bigger;
        text = bigger.text;
        headTruncated = bigger.truncated;
        textSha1 = sha1(text);
        try { refined = { chunks: await academicChunkText(text, Object.assign({ limit: maxChunks + 1 }, chunkOpts), snapshot, { signal: ingestController.signal }) }; } catch (err) { void err; break; }
      }
    }
    const pieces = refined.chunks || [];
    const chunksDetected=pieces.length;
    const limited = headTruncated || pieces.length > maxChunks;
    if (limited) {
      report.truncated += Math.max(1, pieces.length - maxChunks);
      report.truncatedFiles += 1;
      report.limited = true;
      pieces.length = Math.min(pieces.length, maxChunks);
    }
    report.totalChunks += pieces.length;
    tick('chunk', source, { fileChunks: pieces.length });
    if (!text.trim()) { report.skipped += pieces.length; setVectorStatus(target, source, { status: 'pending', chunks: 0, error: '文件为空' }); continue; }
    const texts = pieces.map((p) => p.text);
    const embeddingTexts = pieces.map(p => p.textEmbedding || p.text);
    const stageDir = path.join(libraryDir(target), '_staging');
    const previousStage = readVectorStatusAll(target)[source];
    const canResume = !forceReembed && previousStage?.status === 'partial' && previousStage.fingerprint === textSha1 &&
      previousStage.indexSignature === indexSignature && previousStage.chunksTotal === pieces.length &&
      previousStage.stageFile && path.dirname(path.resolve(previousStage.stageFile)) === path.resolve(stageDir) &&
      fs.existsSync(previousStage.stageFile) && Number.isInteger(previousStage.stageBytes) && previousStage.stageBytes >= 0 &&
      previousStage.stageBytes <= fs.statSync(previousStage.stageFile).size;
    const revision = canResume ? previousStage.revision : crypto.randomUUID();
    const ids = pieces.map((p, i) => baseId + '@' + revision + '#' + i);
    const sourceRevision=doc._sourceInfo?.sourceRevision || 'text-v1:'+crypto.createHash('sha256').update(text).digest('hex');
    const metadatas = pieces.map((p, i) => ({
      source, title, kind, chunkIndex: i, ts: now, _embedding: snapshot.signature, _revision: revision,sourceRevision,
      offsetBasis:'original-v2',
      heading: p.heading || '',
      chapterPath: p.chapterPath && p.chapterPath.length ? JSON.stringify(p.chapterPath) : '',
      paragraphId: p.paragraphId || '',
      sentenceStart: Number(p.sentenceStart || 0), sentenceEnd: Number(p.sentenceEnd || 0),
      charStart: Number(p.charStart || 0), charEnd: Number(p.charEnd || 0),
      parentId: p.parentId ? baseId + p.parentId : '',
      boundaryMethod: p.boundaryMethod || '',
      overlap: Number(p.overlap || 0),
      discipline, tokenCount: Number(p.tokens || 0), tokenCountMethod: p.tokenCountMethod || 'estimated',
      parentStart: Number(p.parentStart ?? p.charStart ?? 0), parentEnd: Number(p.parentEnd ?? p.charEnd ?? 0),
      parentContextStart:Number(p.parentContextStart??p.charStart??0),parentContextEnd:Number(p.parentContextEnd??p.charEnd??0),
      parentText: p.parentText || '', parentTruncated: Boolean(p.parentTruncated),
      academicFunction: JSON.stringify(p.academicFunction || ['unknown']),
    }));
    fs.mkdirSync(stageDir, { recursive: true });
    const stageFile = canResume ? previousStage.stageFile : path.join(stageDir, revision + '.jsonl');
    let done = canResume ? Number(previousStage.chunksDone || 0) : 0;
    tick('staging',source,{fileChunks:pieces.length,done,note:canResume?'已恢复暂存进度，继续处理剩余分块':'准备生成向量，新版本发布前保留原版本'});
    let stageBytes = canResume ? Number(previousStage.stageBytes || 0) : 0;
    if (canResume) fs.truncateSync(stageFile, stageBytes);
    else fs.writeFileSync(stageFile, '');
    if (!doc.filePath) fs.writeFileSync(stageFile + '.source', text, 'utf8');
    const window = Math.max(16, Math.min(1024, Number(process.env.ZVEC_EMBED_WINDOW || 64)));
    const stageStatus = async (error = '') => {
      setVectorStatus(target, source, { status: 'partial', chunks: done, chunksDone: done, chunksTotal: pieces.length,
        plannedChunks:pieces.length,chunksDetected,totalChunksExact:!limited,chunkLimit:maxChunks,warning:'',
        fingerprint: textSha1, indexSignature, embeddingSignature: snapshot.signature, revision, stageFile, stageBytes,
        headTruncated, limited, error });
      await flushMetadata({directory:libraryDir(target)});
    };
    try {
      for (let w = done; w < pieces.length; w += window) {
        if (ingestAbortRequested) throw new Error('ingest aborted: 已保存暂存进度，原版本保留');
        await waitForMemoryBudget({signal:ingestController.signal,onWait:s=>tick('memory-wait',source,{fileChunks:pieces.length,done,note:s.note})});
        const end = Math.min(pieces.length, w + window);
        const hooks = { signal: ingestController.signal, onRetry: (info) => tick('retry', source, { fileChunks: pieces.length, done,
          note: info?.split ? (info.reason==='transport'?'连接连续失败，减小批次重试':'请求过大，拆批重试') : (info.code?'嵌入重试 ['+info.code+']：':'嵌入重试：')+info.error }) };
        const vectors = preVector ? [preVector] : await embedTexts(embeddingTexts.slice(w, end), snapshot.override, null, hooks);
        if (vectors.length !== end - w || vectors.some((v) => v.length !== snapshot.identity.dimension || v.some((n) => !Number.isFinite(n)))) {
          throw new Error('向量维度或数值不合法；未修改已发布版本');
        }
        for (let b = w; b < end; b += 64) {
          const e = Math.min(end, b + 64);
          const batch = { ids: ids.slice(b, e), embeddings: vectors.slice(b - w, e - w),
            documents: texts.slice(b, e), metadatas: metadatas.slice(b, e) };
          fs.appendFileSync(stageFile, JSON.stringify(batch) + '\n');
        }
        const fd = fs.openSync(stageFile, 'r+');
        try { fs.fsyncSync(fd); stageBytes = fs.fstatSync(fd).size; } finally { fs.closeSync(fd); }
        done = end;
        await stageStatus();
        tick('staging', source, { fileChunks: pieces.length, done, note: '新向量已暂存，原版本仍可检索' });
      }
      if (ingestAbortRequested) throw new Error('ingest aborted: 已保存暂存进度');
      if(options.expectedVersion)await assertSourceVersion(target,source,options.expectedVersion);
      const sourceStat = sourceStatAtRead;
      const previousSourceFile = readFileIndex(target).files[source]?.sourceFile;
      let sourceFile = doc.filePath && previousSourceFile && path.resolve(doc.filePath) === path.resolve(libraryDir(target), previousSourceFile)
        ? previousSourceFile : null;
      if (!doc.filePath) {
        sourceFile = path.join('_sources', sha1(source) + '@' + revision + '.txt');
        fs.mkdirSync(path.join(libraryDir(target), '_sources'), { recursive: true });
        fs.renameSync(stageFile + '.source', path.join(libraryDir(target), sourceFile));
      }
      const coverage = { limited, indexedChars: pieces.at(-1)?.charEnd + 1 || 0, readChars: text.length,
        sourceBytes: sourceStat?.size ?? Buffer.byteLength(text, 'utf8') };
      const index = { title, kind, chunks: pieces.length, bytes: Buffer.byteLength(text, 'utf8'),
        sha1: textSha1, ts: now, sourceMtime: sourceStat?.mtimeMs ?? null, sourceSize: sourceStat?.size ?? null,
        sourceFile, sourceSignature:sourceFile?fileSignature(path.resolve(libraryDir(target),sourceFile)):doc._sourceInfo?.signature || null,
        sourceRevision,
        indexSignature, embeddingSignature: snapshot.signature, revision,
        indexOptions: { discipline, noChunk: Boolean(doc.noChunk), preVector: Boolean(preVector), title, kind }, ...coverage };
      const manifest = { chunks: pieces.length, headTruncated, indexSignature, revision,
        embeddingSignature: snapshot.signature, ...coverage };
      const status = { status: limited ? 'limited' : 'ready', chunks: pieces.length,
        chunksDone: pieces.length, chunksTotal: limited?null:pieces.length, plannedChunks:pieces.length,
        chunksDetected,totalChunksExact:!limited,chunkLimit:maxChunks,fingerprint: textSha1, indexSignature,
        embeddingSignature: snapshot.signature, stageFile: null, stageBytes: 0, revision, headTruncated, ...coverage,
        error:'',warning:limited?(headTruncated?'部分入库：达到单次读取预算或分块上限，完整原文仍可全文检索。':'部分入库：已发布 '+pieces.length+' 块；全文总块数尚未统计。请在向量化服务中调整单文件分块上限后重新向量化。'):'' };
      if(doc.filePath&&doc._sourceInfo?.signature&&fileSignature(String(doc.filePath))!==doc._sourceInfo.signature)throw new Error('源文件在向量化期间已变更，保留旧版本，稍后重新处理');
      preparePublication(target, source, { revision, stageFile, sha1: textSha1, index, manifest, status,
        previousSourceFile: previousSourceFile !== sourceFile ? previousSourceFile : null });
      await recoverPublication(target, source);
      const retained=sourceFile?path.resolve(libraryDir(target),sourceFile):doc.filePath;if(retained)scheduleTextIndex([retained]);
      if (previousStage?.stageFile !== stageFile) discardStage(target, previousStage?.stageFile);
      report.inserted += pieces.length;
      report.completedVectors += pieces.length;
      report.vectorBytes += pieces.length * snapshot.identity.dimension * 4;
      report.fileDone = !limited;
      invalidateLibraryCounts();
      await flushMetadata({directory:libraryDir(target)});
      try { fs.unlinkSync(stageFile); } catch {}
      if (config.chunk.academicTags) emitChange({ type: 'chunk-inserted', library: target, collection: target, ids: ids.slice(0, 200), source });
    } catch (err) {
      const msg = String(err?.message || err);
      report.failed += Math.max(1, pieces.length - done);
      await stageStatus(msg.slice(0, 300));
      console.error('[store] 发布未完成，保留数据与恢复记录 ' + source + ' @' + target + ': ' + msg);
      if(/database is locked/i.test(msg))console.error('[store] 数据库锁诊断：'+err.stack);
      if (isHnswError(err)) noteLibraryError(target, err);
      emitProgress({ jobId, origin, phase: 'error', done, total: pieces.length, source, library: target, error: msg });
    }
  }
  report.libraries = [...touched];
  emitProgress({ jobId, origin, phase: report.failed?'done-with-errors':report.limited?'done-limited':'done', limited:report.limited,
    done: report.inserted, total: report.totalChunks, source: null, library: target, collection: target });
  report.ms = Date.now() - t0;
  return report;
}

export async function saveFileText(body) {
  const source = String((body && body.source) || '');
  if (!source) throw new Error('source required');
  const library = (body && (body.library || body.collection)) ? canonicalLibraryId(String(body.library || body.collection)) : libraryForSourcePath(source);
  if (!library) throw new Error('没有可用目标库');
  const text = String((body && body.text) || '');
  const title = String((body && body.title) || source);
  const kind = String((body && body.kind) || 'text');
  return withSourceWrite(library,source,async()=>{
  if(body.expectedVersion)await assertSourceVersion(library,source,body.expectedVersion);
  if (!text.trim()) {
    await deleteBySourceLocked(source, { collection: library });
    return { ok: true, library, inserted: 0, limited: false, report: { failed: 0, inserted: 0, fileDone: true, cleared: true } };
  }
  const report = await ingestOne([{ source, title, kind, text }], { collection: library, origin: 'edit', forceReembed: true,expectedVersion:body.expectedVersion });
  return { ok: report.failed === 0, library, report, inserted: report.inserted, limited: report.limited, stats: await localStats(library) };
  });
}

export async function reembedSource(body) {
  const source = String(body?.source || '');
  const library = body?.library || body?.collection || libraryForSourcePath(source);
  return withSourceWrite(library, source, () => reembedSourceLocked({ ...body, collection: library }));
}
async function reembedSourceLocked(body) {
  const source = String((body && body.source) || '');
  const library = (body && (body.library || body.collection)) ? canonicalLibraryId(String(body.library || body.collection)) : libraryForSourcePath(source);
  if (!library) throw new Error('没有可用目标库');
  const index = readFileIndex(library).files[source];
  const record = libraryRecord(library);
  let filePath;
  let observedSourceStat;
  if (index?.sourceFile) {
    filePath = path.resolve(libraryDir(library), index.sourceFile);
    if (!filePath.startsWith(path.resolve(libraryDir(library), '_sources') + path.sep)) throw new Error('invalid retained source path');
  }
  if (record?.kind === 'file' && record.watchBound) {
    const original = path.resolve(config.watch.dir, source);
    if (!original.startsWith(path.resolve(config.watch.dir) + path.sep)) throw new Error('invalid source path');
    const stat = fs.statSync(original);
    observedSourceStat = stat;
    if (!filePath || stat.size !== index.sourceSize || Math.round(stat.mtimeMs) !== Math.round(index.sourceMtime)) filePath = original;
  }
  const file = filePath ? { title: index?.title || source, kind: index?.kind || 'file', filePath } : await readFileText(library, source);
  if (!file || (!file.filePath && !file.text)) throw new Error('source not found: ' + source);
  const report = await ingestOne([{ source, ...file }], { collection: library, origin: 'reembed', forceReembed: true, observedSourceStat });
  return { ok: report.failed === 0, library, report, inserted: report.inserted, limited: report.limited };
}

// ---------------------------------------------------------------- 检索

function chromaQueryToResults(res, library) {
  const ids = (res.ids || [])[0] || [];
  const dists = (res.distances || [])[0] || [];
  const docs = (res.documents || [])[0] || [];
  const metas = (res.metadatas || [])[0] || [];
  return ids.map((id, i) => {
    const m = metas[i] || {};
    const tag = library ? getAcademicTag(library, id) : null;
    return {
      id,
      score: Number.isFinite(dists[i]) ? Math.max(0, Math.min(1, 1 - dists[i])) : 0,
      vectors: {},
      library: library || null,sourceRevision:m.sourceRevision || null,vectorRevision:m._revision || null,
      fields: {
        text: docs[i] || '',offsetBasis:m.offsetBasis || '',
        parentText:m.parentText || null,parentTruncated:Boolean(m.parentTruncated),parentContextStart:m.parentContextStart??null,parentContextEnd:m.parentContextEnd??null,
        author:m.author||null,year:m.year||null,pageStart:m.pageStart??null,pageEnd:m.pageEnd??null,
        source: m.source || '', title: m.title || '', kind: m.kind || 'text', chunkIndex: Number(m.chunkIndex || 0), ts: Number(m.ts || 0),
        heading: m.heading || '',
        chapterPath: m.chapterPath || '',
        paragraphId: m.paragraphId || '',
        sentenceStart: Number(m.sentenceStart || 0), sentenceEnd: Number(m.sentenceEnd || 0),
        charStart: Number(m.charStart || 0), charEnd: Number(m.charEnd || 0),
        parentId: m.parentId || '',
        boundaryMethod: m.boundaryMethod || '',
        overlap: Number(m.overlap || 0),
        discipline: m.discipline || '',
        tokenCount: Number(m.tokenCount || 0),
        academicFunction: tag ? (tag.functions || []) : [],
      },
    };
  });
}

function pickLibrary(explicit) {
  const e = explicit ? canonicalLibraryId(String(explicit).trim()) : '';
  if (e && e !== 'all') return e;
  return active || null;
}

export async function search(params, outMeta) {
  if(!params[QUERY_SLOT])return queryGate.run(()=>search({...params,[QUERY_SLOT]:true},outMeta),params.signal);
  const library = pickLibrary(params.collection);
  const topk = clampTopk(params.topk);
  // 与入库端对称:查询也过 normalizeText(剥 HTML、折叠空白),否则
  // 同样的文本在入库时被清洗、查询时原样嵌入,两边向量对不上。
  const rawQuery = String(params.query || '');
  const query = rawQuery.trim();
  if (!query.trim() && !params.vector?.length) throw new Error('query is required');
  if (params.mode === 'fts') {
    return keywordFallbackResults(library, query, topk, params, outMeta);
  }
  if (!library) throw noLibraryError();
  const minScore = (config.search && config.search.minScore) || 0;
  const fallback = async (why) => {
    if (outMeta) { outMeta.degraded = true; outMeta.note = why; }
    if (params.filter) return []; // Never silently broaden a filtered query.
    return keywordFallbackResults(library, query, topk, params, outMeta);
  };
  let vector;
  const querySnapshot = embeddingSnapshot();
  const embeddingSignature = params.embeddingSignature || (!params.vector?.length ? querySnapshot.signature : null);
  try {
    params.signal?.throwIfAborted();
    if(pendingPublications(library).length)throw new Error('库中有待恢复的发布版本，使用原文回退检索');
    if (params.embeddingError) throw new Error(params.embeddingError);
    vector = params.vector && params.vector.length ? params.vector : (await embedTexts([query], querySnapshot.override,null,{signal:params.signal}))[0];
  } catch (err) {
    return fallback('向量不可用(' + String(err && err.message ? err.message : err) + '),已回退关键词检索');
  }
  let res;
  try {
    let where = filterToWhere(params.filter);
    if (embeddingSignature) where = where ? { $and: [where, { _embedding: embeddingSignature }] } : { _embedding: embeddingSignature };
    res = await queryLibrary(library, vector, topk, where,params.signal);
  } catch (err) {
    return fallback('向量检索失败(' + String(err && err.message ? err.message : err) + '),已回退关键词检索');
  }
  let results = chromaQueryToResults(res, library);
  if (minScore > 0 && results.length) {
    const kept = results.filter((r) => r.score >= minScore);
    if (!kept.length) return fallback('向量命中均低于阈值(' + minScore + '),已回退关键词检索');
    results = kept;
  }
  if (!results.length) return fallback('当前模型没有兼容的向量命中；旧索引可能需重新向量化，已回退关键词检索');
  return results;
}

// One document-oriented full-text path for REST, MCP, quick search and fallbacks.
export async function prepareFulltextIndex(){
 const pending=new Set(),disk=await freshTextFiles(config.watch.dir),roots=new Map();let visited=0;
 for(const rec of registryList()){
  let files;try{files=readFileIndex(rec.id).files || {};}catch{continue;}
  for(const source of Object.keys(files)){try{const doc=await resolveSourceDocumentAsync(rec.id,source,roots);if(doc.file)pending.add(doc.file);}catch{}if(++visited%100===0)await new Promise(r=>setImmediate(r));}
 }
 for(const source of disk.files){const library=libraryForSource(source);if(library){try{const doc=await resolveSourceDocumentAsync(library,source,roots);if(doc.file)pending.add(doc.file);}catch{}}if(++visited%100===0)await new Promise(r=>setImmediate(r));}
 scheduleTextIndex(pending);return {scheduled:pending.size};
}

export async function fulltextSearch(params = {}) {
  if(!params[QUERY_SLOT]){
   const queueDeadline=params.backgroundJob?null:AbortSignal.timeout(1000),admission=queueDeadline?(params.signal?AbortSignal.any([params.signal,queueDeadline]):queueDeadline):params.signal;
   let admitted=false;
   try{return await queryGate.run(()=>{admitted=true;return fulltextSearch({...params,[QUERY_SLOT]:true});},admission);}
   catch(error){if(!admitted&&!params.signal?.aborted&&queueDeadline?.aborted)throw new Error('检索队列繁忙，请稍后重试或使用 zvec_fulltext_start 后台检索');throw error;}
  }
  const query=String(params.query || '').trim(),topk=clampTopk(params.topk);documentMatcher(query);
  const disk=await freshTextFiles(config.watch.dir,params.signal);
  ensureLibraries();
  const requested=params.library || params.collection;
  const scoped=requested && requested!=='all' ? canonicalLibraryId(String(requested)) : null;
  const libs=registryList().filter(r=>!scoped || r.id===scoped);
  if(scoped&&!libs.length)throw noLibraryError();
  const names=new Set(libs.map(r=>r.id)), docs=new Map(), handled=new Set(), failed=[...disk.failed];
  const indexed=new Map(),metadataUnavailable=new Set();
  for(const rec of libs){try{indexed.set(rec.id,readFileIndex(rec.id).files || {});}catch(err){indexed.set(rec.id,{});metadataUnavailable.add(rec.id);failed.push({library:rec.id,error:'文献目录不可读：'+err.message});}}
  const condition=params.filter ? String(params.filter).match(/^([a-zA-Z_]+)\s*(!=|=)\s*['"]([^'"]*)['"]$/) : null;
  if(params.filter&&(!condition||!['source','title','kind','dynasty','period','place'].includes(condition[1])))
    throw new Error("全文过滤支持 source/title/kind/dynasty/period/place = '值' 或 != '值'");
  const accepts=meta=>!condition || (condition[2]==='=' ? String(meta[condition[1]] || '')===condition[3] : String(meta[condition[1]] || '')!==condition[3]);
  let prepared=0;
  for(const rec of libs){
    for(const [source,info] of Object.entries(indexed.get(rec.id))){
      params.signal?.throwIfAborted();if(++prepared%64===0)await new Promise(r=>setImmediate(r));
      handled.add(rec.id+'\0'+source);
      const meta={...info,...getFileMeta(rec.id,source),source,title:info.title || path.basename(source),kind:info.kind || 'file'};
      if(!accepts(meta))continue;
      docs.set(rec.id+'\0'+source,{library:rec.id,source,title:meta.title,meta});
    }
  }
  for(const source of disk.files){
    params.signal?.throwIfAborted();if(++prepared%64===0)await new Promise(r=>setImmediate(r));
    const library=libraryForSource(source);
    if(!library||!names.has(library)||metadataUnavailable.has(library)||handled.has(library+'\0'+source))continue;
    const meta={...getFileMeta(library,source),source,title:path.basename(source),kind:'file'};
    if(!accepts(meta))continue;
    docs.set(library+'\0'+source,{library,source,title:meta.title,meta});
  }
  const unavailable=new Map();
  // Scan the original-backed sources first. Legacy source discovery is a
  // separate, bounded and cancellable second phase, needed only below topk.
  const localDocs=[...docs.values()].sort((a,b)=>(a.library+'\0'+a.source).localeCompare(b.library+'\0'+b.source));
  const roots=new Map(),budgetMs=params.backgroundJob?undefined:Math.max(50,Math.min(15000,Number(params.budgetMs)||Number(process.env.ZVEC_FULLTEXT_BUDGET_MS)||8000));
  const local=await searchDocuments({documents:localDocs,query,limit:topk,signal:params.signal,readLegacy:null,concurrency:1,budgetMs,
   resolveDocument:d=>resolveSourceDocumentAsync(d.library,d.source,roots),onProgress:params.onProgress});
  if(local.timedOut)failed.push({stage:'search',code:'SEARCH_BUDGET_EXCEEDED',error:'全文检索达到单次时间预算，尚未查完；请使用后台全文检索，不能据此判断没有匹配。'});
  if(local.timedOut||local.results.length>=topk)return {ok:true,mode:'fts',semantic:false,libraries:[...names],collections:[...names],results:local.results,
   partial:local.timedOut||failed.length>0||local.failed.length>0,failed:[...failed,...local.failed],timedOut:local.timedOut,canContinue:local.timedOut,
   coverage:{documents:docs.size,scanned:local.scanned,failed:failed.length+local.failed.length,stoppedEarly:true},
   note:local.timedOut?'本次检索达到时间预算，结果不完整，不能据此判断没有匹配。请使用 zvec_fulltext_start 发起后台检索，再用 zvec_search_status 轮询。':'已达到返回条数上限。'};
  const legacyDeadline=AbortSignal.timeout(params.backgroundJob?300000:Math.max(500,Math.min(30000,Number(process.env.ZVEC_LEGACY_SEARCH_BUDGET_MS)||5000)));
  const legacySignal=params.signal?AbortSignal.any([params.signal,legacyDeadline]):legacyDeadline;
  const legacyDiscovery=libs.filter(rec=>!metadataUnavailable.has(rec.id)&&fs.existsSync(path.join(libraryDir(rec.id),'chroma.sqlite3')));
  if(local.results.length<topk)await mapBounded(legacyDiscovery,2,async rec=>{
    try{for(let offset=0;;offset+=256){legacySignal.throwIfAborted();
      const r=await chroma.get(rec.id,{offset,limit:256,include:['metadatas']},{timeoutMs:3000,retries:0,signal:legacySignal});
      for(const meta of r.metadatas || []){const source=meta?.source;if(!source||docs.has(rec.id+'\0'+source)||!accepts(meta))continue;docs.set(rec.id+'\0'+source,{library:rec.id,source,title:meta.title || source,meta});}
      if((r.ids || []).length<256)break;
    }}catch(err){if(params.signal?.aborted)throw err;failed.push({library:rec.id,error:err.message});unavailable.set(rec.id,err);}
  },params.signal);
  async function* readLegacy(doc,signal){
    if(unavailable.has(doc.library))throw unavailable.get(doc.library);
    try{for await(const chunk of legacyPieces(doc.library,doc.source,{signal:legacySignal}))yield chunk.newText;}
    catch(err){if(err.code==='SIDECAR_DOWN')unavailable.set(doc.library,err);throw err;}
  }
  const legacy=local.results.length>=topk?{results:[],failed:[],scanned:0,stoppedEarly:true}:await searchDocuments({documents:[...docs.values()].filter(d=>!d.file),query,limit:topk-local.results.length,signal:params.signal,readLegacy,concurrency:2});
  const result={results:[...local.results,...legacy.results],scanned:local.scanned+legacy.scanned,stoppedEarly:local.stoppedEarly||legacy.stoppedEarly};
  failed.push(...local.failed,...legacy.failed);
  return {ok:true,mode:'fts',semantic:false,libraries:[...names],collections:[...names],results:result.results,
    partial:failed.length>0,failed,nextCursor:null,coverage:{documents:docs.size,scanned:result.scanned,failed:failed.length,stoppedEarly:result.stoppedEarly,legacySources:[...docs.values()].filter(d=>!d.file).length},
    note:'全文匹配完整原文，忽略排版空白；多个词按文档 AND 匹配。缺少原文的旧库使用已入库内容。'};
}
async function keywordFallbackResults(library, query, topk, params = {}, outMeta) {
  const result=await fulltextSearch({...params,query,topk,collection:library || 'all'});
  if(outMeta)outMeta.fulltext={partial:result.partial,failed:result.failed,coverage:result.coverage,note:result.note};
  return result.results;
}

function sourceInLibrary(library, source) {
  if (!library) return true;
  const rec = libraryRecord(library);
  if (!rec) return false;
  if (rec.kind === 'file') return rec.source === source;
  if (rec.kind === 'root') return String(source).replaceAll('\\', '/').startsWith(rec.rootFolder + '/');
  return Boolean(readFileIndex(library).files?.[source]);
}

// 统一入口:检索撞到索引错误时登记一次(读也失败 = 该库索引坏了,
// 由 watcher 的连续失败计数决定是否自动重建)。
async function queryLibrary(library, vector, topk, where,signal) {
  try {
    return await chroma.query(library, [vector], topk, where,{signal});
  } catch (err) {
    if (isHnswError(err)) noteLibraryError(library, err);
    throw err;
  }
}

export async function hybridSearch(params, outMeta) {
  if(!params[QUERY_SLOT])return queryGate.run(()=>hybridSearch({...params,[QUERY_SLOT]:true},outMeta),params.signal);
  const library = pickLibrary(params.collection);
  if (!library) throw noLibraryError();
  const topk = clampTopk(params.topk);
  const query = String(params.query || '').trim();
  const candidates = await search({ ...params, mode: 'vector', topk: Math.min(MAX_TOPK, topk * 3) }, outMeta);
  if (outMeta?.degraded || candidates.some((r) => r.method === 'keyword')) return candidates.slice(0, topk);
  const keywords = params.filter ? [] : await keywordFallbackResults(library, query, topk,params,outMeta);
  // Reciprocal-rank fusion preserves semantic candidates and promotes exact text/title matches.
  const scores = new Map();
  const rows = new Map();
  for (const [list, weight] of [[candidates, 1], [keywords, 1]]) {
    const seen = new Set();
    list.forEach((r, index) => {
      const key = r.fields.source || r.id;
      if (seen.has(key)) return;
      seen.add(key);
      scores.set(key, (scores.get(key) || 0) + weight / (60 + index + 1));
      if (!rows.has(key)) rows.set(key, r);
    });
  }
  return [...rows].map(([key, r]) => ({ ...r, similarity: r.score,
    score: scores.get(key) * 30, method: 'hybrid' }))
    .sort((a, b) => b.score - a.score).slice(0, topk);
}

export async function searchByVector(params) {
  if(!params[QUERY_SLOT])return queryGate.run(()=>searchByVector({...params,[QUERY_SLOT]:true}),params.signal);
  const library = pickLibrary(params.collection);
  if (!params.vector || !params.vector.length) throw new Error('vector required');
  if (!library) throw noLibraryError();
  const res = await queryLibrary(library, params.vector, clampTopk(params.topk), filterToWhere(params.filter),params.signal);
  return chromaQueryToResults(res, library);
}

function noLibraryError() {
  const err = new Error('未选择库:请先在「库管理」新建/选择一个库,或使用「全部库统一检索」');
  err.code = 'NO_LIBRARY';
  return err;
}

// ---------------------------------------------------------------- 父级重建(不再落侧车)

// 把同一 parentId 的子块按 chunkIndex 拼回父级全文。
// 子块之间可能有整句重叠(受控 overlap),用「最长后缀 == 前缀」去重。
function mergeOverlapping(pieces) {
  let out = '';
  for (const t of pieces) {
    if (!t) continue;
    if (!out) { out = t; continue; }
    const max = Math.min(out.length, t.length);
    let k = 0;
    for (let n = max; n > 0; n -= 1) {
      if (out.endsWith(t.slice(0, n))) { k = n; break; }
    }
    out += t.slice(k);
  }
  return out;
}

async function rebuildParent(library, parentId) {
  if (!library || !parentId) return null;
  let r;
  try { r = await chroma.get(library, { where: { parentId }, include: ['documents', 'metadatas'] }); } catch (err) { return null; }
  const ids = r.ids || [];
  if (!ids.length) return null;
  const docs = r.documents || [];
  const metas = r.metadatas || [];
  const rows = ids.map((id, i) => ({ id, text: docs[i] || '', m: metas[i] || {} }))
    .sort((a, b) => Number(a.m.chunkIndex || 0) - Number(b.m.chunkIndex || 0));
  const text = mergeOverlapping(rows.map((x) => x.text));
  const first = rows[0].m;
  const last = rows[rows.length - 1].m;
  return {
    parentId,
    text,
    heading: first.heading || '',
    chapterPath: first.chapterPath || '',
    paragraphId: first.paragraphId || '',
    sentenceStart: Number(first.sentenceStart || 0),
    sentenceEnd: Number(last.sentenceEnd || 0),
    chunks: rows.length,
    library,
  };
}

// 上下文回取:检索命中子块 → 按 parentId 重建父级(段落/论证单元)全文
export async function getChunkContext(params) {
  const id = String(params.id || '');
  if (!id) throw new Error('id required');
  // 未指定库时逐库找该块(允许前端只传 chunk id)
  const candidates = params.collection && String(params.collection) !== 'all'
    ? [canonicalLibraryId(String(params.collection))]
    : [...new Set([pickLibrary(null), ...registryList().map((r) => r.id)].filter(Boolean))];
  let hit = null;
  let hitLibrary = null;
  for (const lib of candidates) {
    try {
      const r = await chroma.get(lib, { ids: [id], include: ['documents', 'metadatas'] });
      if ((r.ids || []).length) { hit = r; hitLibrary = lib; break; }
    } catch (err) { void err; }
  }
  if (!hit) return { ok: false, error: 'chunk not found' };
  const metas = hit.metadatas || [];
  const parentId = (metas[0] && metas[0].parentId) || '';
  const parent = metas[0]?.parentText ? { id: parentId, text: metas[0].parentText, charStart: metas[0].parentContextStart, charEnd: metas[0].parentContextEnd,
    chapterPath:JSON.parse(metas[0].chapterPath||'[]'), truncated: Boolean(metas[0].parentTruncated) } : parentId ? await rebuildParent(hitLibrary, parentId) : null;
  return {
    ok: true,
    library: hitLibrary,
    chunk: { id, text: (hit.documents || [])[0] || '', fields: { ...(metas[0] || {}), text: (hit.documents || [])[0] || '' } },
    parent: parent || null,
  };
}

// 跨库统一检索:遍历全部库分别检索,按来源去重、保留最高分、标注命中库。
export async function unifiedSearch(params) {
  if(!params[QUERY_SLOT])return queryGate.run(()=>unifiedSearch({...params,[QUERY_SLOT]:true}),params.signal);
  const mode = params.mode || 'vector';
  if(mode==='fts')return fulltextSearch({...params,collection:params.unified?'all':params.collection});
  const query = String(params.query || '').trim();
  if (!query.trim() && !params.vector?.length) throw new Error('query is required');
  let vector = params.vector, embeddingError;
  const querySnapshot = embeddingSnapshot();
  const embeddingSignature = params.embeddingSignature || (!vector?.length ? querySnapshot.signature : null);
  if (mode !== 'fts' && !vector?.length) {
    try { vector = (await embedTexts([query], querySnapshot.override,null,{signal:params.signal}))[0]; }
    catch (err) { embeddingError = err.message; }
  }
  params = { ...params, query, vector, embeddingError, embeddingSignature };
  const topk = clampTopk(params.topk || 20);
  const libs = registryList().filter((r) => params.library && params.library !== 'all' ? r.id === canonicalLibraryId(String(params.library)) : true);
  const names = libs.map((r) => r.id);
  if (!names.length) return { ok: true, mode, libraries: [], collections: [], results: [] };
  const bySource = new Map();
  const failed = [];
  const degradedLibs = [];
  const warnings = [];
  await mapBounded(names,Math.max(1,Math.min(4,Number(process.env.ZVEC_CROSS_LIBRARY_CONCURRENCY)||2)),async lib=>{
    const meta = {};
    try {
      let res;
      if (mode === 'hybrid') res = await hybridSearch(Object.assign({}, params, { collection: lib, topk }), meta);
      else if (mode === 'fts') res = await search(Object.assign({}, params, { collection: lib, mode: 'fts', topk }));
      else res = await search(Object.assign({}, params, { collection: lib, mode: 'vector', topk }), meta);
      if (meta.degraded) { degradedLibs.push(lib); warnings.push({ library: lib, note: meta.note }); }
      for (const r of (res || [])) {
        const key = lib + '\0' + ((r.fields && r.fields.source) || r.id);
        if (!key) continue;
        const prev = bySource.get(key);
        if (!prev || r.score > prev.score) bySource.set(key, Object.assign({}, r, { library: lib, _library: lib, _collection: lib }));
      }
    } catch (err) {
      failed.push({ library: lib, error: String(err && err.message ? err.message : err) });
      if (isHnswError(err)) noteLibraryError(lib, err);
    }
  },params.signal);
  const results = [...bySource.values()].sort((a, b) => b.score - a.score).slice(0, topk);
  return { ok: true, mode, semantic: Boolean(config.embed.baseUrl), libraries: names, collections: names, failed, degraded: degradedLibs, warnings, results };
}

// 跨库交叉验证检索:①全部库向量检索 ②全局关键词(侧车,天然跨库)
export async function unifiedCrossSearch(params){
 if(!params[QUERY_SLOT])return queryGate.run(()=>unifiedCrossSearch({...params,[QUERY_SLOT]:true}),params.signal);
 const query=String(params.query||'').trim(),topk=clampTopk(params.topk||20);
 const [vectorSearch,literal]=await Promise.all([unifiedSearch({...params,query,mode:'vector',topk:MAX_TOPK}),fulltextSearch({...params,query,topk:MAX_TOPK})]);
 const versions=new Map();
 function collect(hit,method){const f=hit.fields||{},source=f.source;if(!source)return;const revision=hit.sourceRevision || null,library=hit.library;
  // A shared filename or two unknown versions is not proof of corroboration.
  const key=library+'\0'+source+'\0'+(revision||'unknown:'+method);let item=versions.get(key);
  if(!item){item={source,library,revision,methods:new Set(),sample:{title:f.title,source,snippet:String(f.text||'').slice(0,120),score:hit.score}};versions.set(key,item);}item.methods.add(method);
 }
 for(const hit of vectorSearch.results)collect(hit,hit.method==='keyword'?'keyword':'vector');
 for(const hit of literal.results)collect(hit,'keyword');
 const results=[...versions.values()].map(item=>{const verified=Boolean(item.revision)&&item.methods.size>=2;return {source:item.source,sourceRevision:item.revision,methods:[...item.methods].sort(),libraries:[item.library],collections:[item.library],confidence:verified?1:0,verified,
  note:verified?'同一原文版本的向量与全文命中':item.revision?'单方法或不同版本命中':'原文版本未知，未作交叉验证',sample:item.sample};}).sort((a,b)=>b.confidence-a.confidence||String(a.source).localeCompare(String(b.source))).slice(0,topk);
 return {ok:true,mode:'cross-unified',query,partial:Boolean(literal.partial||vectorSearch.failed.length),failed:[...vectorSearch.failed,...literal.failed],degraded:vectorSearch.degraded,libraries:vectorSearch.libraries,collections:vectorSearch.collections,totalHits:versions.size,verified:results.filter(r=>r.verified).length,results};
}

export function fetchDocs(params) {
  const library = pickLibrary(params.collection);
  if (!library) return Promise.reject(noLibraryError());
  return chroma.get(library, { ids: params.ids, where: params.where, limit: params.limit, include: ['documents', 'metadatas'] }).then((r) => (r.ids || []).map((id, i) => ({
    id,
    library,
    fields: { text: (r.documents || [])[i] || '', ...((r.metadatas || [])[i] || {}) },
  })));
}

export async function listDocs(params) {
  const o = params || {};
  const scope = o.collection && String(o.collection) !== 'all' ? canonicalLibraryId(String(o.collection)) : (o.collection === 'all' ? 'all' : pickLibrary(null));
  const limit = Number(o.limit || 50);
  const offset = Number(o.offset || 0);
  const libs = scope === 'all' ? registryList().map((r) => r.id) : (scope ? [scope] : []);
  if (!libs.length) throw noLibraryError();
  const out = [];
  for (const lib of libs) {
    if (out.length >= limit) break;
    const take = Math.min(limit - out.length, limit);
    try {
      const r = await chroma.get(lib, { limit: take, offset, include: ['documents', 'metadatas'] });
      for (let i = 0; i < (r.ids || []).length; i += 1) {
        out.push({ id: r.ids[i], library: lib, fields: { text: (r.documents || [])[i] || '', ...((r.metadatas || [])[i] || {}) } });
      }
    } catch (err) { void err; }
  }
  return out;
}

export async function getFileText(collection, source) {
  const library = collection ? canonicalLibraryId(String(collection)) : pickLibrary(null);
  if (!library) throw noLibraryError();
  return withSourceWrite(library, source, () => readFileText(library, source));
}
export function resolveSourceDocument(collection,source){
  const library=collection&&collection!=='all'?canonicalLibraryId(String(collection)):libraryForSourcePath(source);
  const rec=library&&libraryRecord(library);if(!rec)throw noLibraryError();
  const index=readFileIndex(library).files[source];
  const safe=(base,relative)=>{const root=fs.realpathSync(base),full=fs.realpathSync(path.resolve(root,relative));if(!full.toLowerCase().startsWith((root+path.sep).toLowerCase()))throw new Error('原文路径不在所属资料目录中');return full;};
  if(index?.sourceFile){try{return {library,source,index,file:safe(path.join(libraryDir(library),'_sources'),path.relative('_sources',index.sourceFile)),origin:'original'};}catch(err){if(err.code!=='ENOENT')throw err;return {library,source,index,file:null,origin:'indexed'};}}
  const bound=((rec.kind==='root'||rec.kind==='file'&&rec.watchBound)&&sourceInLibrary(library,source))||index?.sourceMtime!=null&&libraryForSource(source)===library||!index&&libraryForSourcePath(source)===library;
  if(bound){try{return {library,source,index,file:safe(config.watch.dir,source),origin:'watch'};}catch(err){if(err.code!=='ENOENT')throw err;}}
  if(!index&&!fs.existsSync(path.join(libraryDir(library),'chroma.sqlite3')))throw new Error('该库中没有可读取的原文');return {library,source,index,file:null,origin:'indexed'};
}
export async function resolveSourceDocumentAsync(collection,source,roots=new Map()){
 const library=collection&&collection!=='all'?canonicalLibraryId(String(collection)):libraryForSourcePath(source);
 const rec=library&&libraryRecord(library);if(!rec)throw noLibraryError();
 const index=readFileIndex(library).files[source];
 const safe=async(base,relative)=>{
  if(!roots.has(base))roots.set(base,fs.promises.realpath(base));
  const root=await roots.get(base),full=await fs.promises.realpath(path.resolve(root,relative));
  if(!full.toLowerCase().startsWith((root+path.sep).toLowerCase()))throw new Error('原文路径不在所属资料目录中');return full;
 };
 if(index?.sourceFile){try{return {file:await safe(path.join(libraryDir(library),'_sources'),path.relative('_sources',index.sourceFile))};}catch(e){if(e.code!=='ENOENT')throw e;return {file:null};}}
 const bound=((rec.kind==='root'||rec.kind==='file'&&rec.watchBound)&&sourceInLibrary(library,source))||index?.sourceMtime!=null&&libraryForSource(source)===library||!index&&libraryForSourcePath(source)===library;
 if(bound){try{return {file:await safe(config.watch.dir,source)};}catch(e){if(e.code!=='ENOENT')throw e;}}
 return {file:null};
}
export async function sourceDocumentExists(collection,source,{signal}={}){
 let doc;try{doc=resolveSourceDocument(collection,source);}catch(err){if(err.message==='该库中没有可读取的原文')return false;throw err;}
 if(doc.file||doc.index)return true;
 const r=await chroma.get(doc.library,{where:{source},limit:1,include:['metadatas']},{signal,retries:0,timeoutMs:3000});return Boolean(r.ids?.length);
}
export async function readSourceEvidence(collection,source,options={}){
  const doc=resolveSourceDocument(collection,source);
  if(doc.file){const r=await fileGate.run(()=>textTask({op:'extract',file:doc.file,options},options.signal),options.signal);if(doc.index?.sourceSignature===r.signature&&doc.index.sourceRevision)r.sourceRevision=doc.index.sourceRevision;return {...r,library:doc.library,source,origin:doc.origin,vectorRevision:doc.index?.revision || null};}
  if(options.query){const evidence=await fileGate.run(()=>legacyEvidence(doc.library,source,options),options.signal);return {...evidence,library:doc.library,source,origin:'indexed',sourceRevision:doc.index?.sourceRevision || evidence.sourceRevision,legacy:true};}
  const chunks=await sourceChunks({collection:doc.library,source,query:options.query,limit:options.limit || 10,signal:options.signal});
  return {library:doc.library,source,origin:'indexed',sourceRevision:doc.index?.sourceRevision || chunks[0]?.fields.sourceRevision || null,vectorRevision:doc.index?.revision || chunks[0]?.vectorRevision || null,
    records:chunks.map(c=>({text:c.text,charStart:c.fields.offsetBasis==='original-v2'?c.fields.charStart:null,charEnd:c.fields.offsetBasis==='original-v2'?c.fields.charEnd:null,chunk:c})),legacy:true};
}
function sourceVersion(doc){return doc.file?'file-v1:'+fileSignature(doc.file):doc.index?.revision?'vector-v1:'+doc.index.revision:null;}
async function assertSourceVersion(library,source,expected){
 const doc=resolveSourceDocument(library,source);let actual=sourceVersion(doc);
 if(!actual&&!doc.file&&!doc.index){for await(const chunk of legacyPieces(library,source)){actual=chunk.vectorRevision?'vector-v1:'+chunk.vectorRevision:null;break;}}
 if(actual!==expected)throw new Error('原文版本已变更，请重新加载后再保存');
}
export async function sourcePage({collection,source,offset,maxBytes,signal,expectedVersion}){
 const doc=resolveSourceDocument(collection,source),{library,index}=doc;
 if(doc.file){const r=await textTask({op:'page',file:doc.file,options:{offset,maxBytes}},signal);const version='file-v1:'+r.signature;if(expectedVersion&&version!==expectedVersion)throw new Error('原文版本已变更，请重新加载全文');if(index?.sourceSignature===r.signature&&index.sourceRevision)r.sourceRevision=index.sourceRevision;return {...r,library,source,origin:doc.origin,version};}
 let version=sourceVersion(doc),legacySourceRevision=index?.sourceRevision||null;if(expectedVersion&&version&&version!==expectedVersion)throw new Error('原文版本已变更，请重新加载全文');
 const off=Math.max(0,Math.floor(Number(offset)||0)),limit=Math.max(2,Math.min(1048576,Math.floor(Number(maxBytes)||262144)));
 return fileGate.run(async()=>{let at=0,text='',hasMore=false;
  for await(const chunk of legacyPieces(library,source,{signal})){
   version ||= chunk.vectorRevision?'vector-v1:'+chunk.vectorRevision:null;legacySourceRevision ||= chunk.fields.sourceRevision||null;
   if(expectedVersion&&version!==expectedVersion)throw new Error('原文版本已变更，请重新加载全文');
   const part=chunk.newText.replaceAll('\0','\n\n[缺失分块]\n\n'),end=at+part.length;
   if(end>off&&text.length<limit)text+=part.slice(Math.max(0,off-at),Math.max(0,off-at)+limit-text.length);
   at=end;if(at>off+limit){hasMore=true;break;}
  }
  if(hasMore&&/[\uD800-\uDBFF]$/.test(text))text=text.slice(0,-1);
  return {library,source,origin:'indexed',offset:off,read:text.length,hasMore,size:hasMore?null:at,text,offsetUnit:'characters',version,sourceRevision:legacySourceRevision,vectorRevision:version?.slice('vector-v1:'.length)||null};
 },signal);
}
export async function previewFile({ collection, source,signal }) {
  const page = await sourcePage({collection,source,maxBytes:1024,signal});
  return {library:page.library,source,text:page.text.slice(0,320),origin:page.origin,hasMore:page.hasMore || page.text.length>320};
}
export async function sourceChunks({collection,source,query,limit=20,matchId,signal}){
 const library=canonicalLibraryId(collection);
 return fileGate.run(async()=>{
   const out=[],matcher=query?documentMatcher(query):null;let previous=null;
   for await(const chunk of legacyPieces(library,source,{signal})){
     if(!matcher){out.push(chunk);if(out.length>=limit)break;continue;}
     const before=matcher.result().matchedTerms.length;matcher.push(chunk.newText);const result=matcher.result();
     if(result.matchedTerms.length>before||chunk.id===matchId){if(previous&&out.length<limit&&!out.some(c=>c.id===previous.id))out.push(previous);if(out.length<limit&&!out.some(c=>c.id===chunk.id))out.push(chunk);}
     previous=chunk;if(result.matched)break;
   }
   if(matcher&&!matcher.result().matched)return [];return out;
 },signal);
}
async function readFileText(library, source) {
  const r = await chroma.get(library, { where: { source }, include: ['documents', 'metadatas'] });
  const ids = r.ids || [];
  const docs = r.documents || [];
  const metas = r.metadatas || [];
  if (!ids.length) return null;
  const rows = ids.map((id, i) => ({ id, text: docs[i] || '', m: metas[i] || {} }))
    .sort((a, b) => Number(a.m.chunkIndex || 0) - Number(b.m.chunkIndex || 0));
  const m = rows[0].m;
  return {
    source,
    library,
    title: m.title || source,
    kind: m.kind || 'text',
    chunks: rows.length,
    text: mergeOverlapping(rows.map((x) => x.text)),
    updatedAt: new Date(Number(m.ts || Date.now())).toISOString(),
  };
}

// ---------------------------------------------------------------- 资料仓库(全量目录)

// 全量资料目录:watch/ 全部原文 ∪ 各库已向量化来源。
// 这是"资料仓库必须显示全部资料"的唯一数据源 —— 不再按当前库裁剪,也不再有截断。
export function buildCatalog() {
  const entries = new Map();
  for (const f of watchCatalog()) {
    const source = String(f.rel || '');
    if (!source) continue;
    entries.set(source, {
      source,
      folder: folderOf(source),
      title: path.basename(source),
      size: Number(f.size || 0),
      mtime: Number(f.mtime || 0),
      onDisk: true,
      indexed: false,
      chunks: 0,
      updatedAt: Number(f.mtime || 0),
      libraries: [],
      meta: null,
      effective: { dynasty: '', period: '', place: '' },
      labeled: false,
      vectorStatus: null,
    });
  }
  for (const rec of registryList()) {
    const lib = rec.id;
    let idx,metas,statuses;try{idx=readFileIndex(lib).files || {};metas=readFileMetaAll(lib);statuses=readVectorStatusAll(lib);}catch(err){noteLibraryError(lib,err);continue;}
    for (const [source, info] of Object.entries(idx)) {
      let e = entries.get(source);
      if (!e) {
        e = {
          source,
          folder: folderOf(source),
          title: (info && info.title) || path.basename(source),
          size: Number((info && info.bytes) || 0),
          mtime: Number((info && info.ts) || 0),
          onDisk: false,
          indexed: false,
          chunks: 0,
          updatedAt: 0,
          libraries: [],
          meta: null,
          effective: { dynasty: '', period: '', place: '' },
          labeled: false,
          vectorStatus: null,
        };
        entries.set(source, e);
      }
      e.indexed = true;
      e.chunks += Number((info && info.chunks) || 0);
      e.updatedAt = Math.max(e.updatedAt, Number((info && info.ts) || 0));
      e.libraries.push({ id: lib, label: rec.label || lib, kind: rec.kind, rootFolder: rec.rootFolder || null, chunks: Number((info && info.chunks) || 0),indexed:true, at: (info && info.at) || null });
      const vs = statuses[source];
      if (vs && vs.status && (!e.vectorStatus || (vs.status === 'failed' && e.vectorStatus.status !== 'failed'))) e.vectorStatus = vs;
    }
    // 还没入库、但正在向量化(partial)的文件也要带状态:
    // 几百 MB 的文件要跑很久,界面必须能看见"部分完成 x/y 块",否则看起来像卡住/失败。
    for (const [source, vs] of Object.entries(statuses)) {
      if (!vs || !vs.status) continue;
      let e = entries.get(source);
      if (!e) {
        e = {
          source, folder: folderOf(source), title: path.basename(source), size: 0, mtime: 0,
          onDisk: false, indexed: false, chunks: 0, updatedAt: 0, libraries: [],
          meta: null, effective: { dynasty: '', period: '', place: '' }, labeled: false, vectorStatus: null,
        };
        entries.set(source, e);
      }
      const cur = e.vectorStatus && e.vectorStatus.status;
      if(!e.libraries.some(l=>l.id===lib)){const published=['ready','limited'].includes(vs.status)&&Number(vs.chunks)>0;e.libraries.push({id:lib,label:rec.label||lib,kind:rec.kind,chunks:Number(vs.chunks||0),indexed:published});if(published){e.chunks+=Number(vs.chunks);e.indexed=true;}}
      if (!cur || cur === 'ready' || cur === 'pending' || cur === 'partial') e.vectorStatus = vs;
      if (!e.indexed) e.chunks = Math.max(e.chunks, Number(vs.chunks || 0));
    }
    // 只有标注、没有向量化的来源也要出现在资料仓库里
    for (const source of Object.keys(metas)) {
      if (entries.has(source)){const e=entries.get(source);if(!e.libraries.some(l=>l.id===lib))e.libraries.push({id:lib,label:rec.label||lib,kind:rec.kind,chunks:0,indexed:false});continue;}
      entries.set(source, {
        source, folder: folderOf(source), title: path.basename(source), size: 0, mtime: 0,
        onDisk: false, indexed: false, chunks: 0, updatedAt: 0, libraries: [{id:lib,label:rec.label||lib,kind:rec.kind,chunks:0,indexed:false}],
        meta: null, effective: { dynasty: '', period: '', place: '' }, labeled: false, vectorStatus: null,
      });
    }
  }
  // 合并人工标注(取第一个有标注的库;同一来源通常只属于一个库)
  for (const rec of registryList()) {
    let metas;try{metas=readFileMetaAll(rec.id);}catch{continue;}
    for (const [source, meta] of Object.entries(metas)) {
      const e = entries.get(source);
      if (!e) continue;
      if(e.labeled)continue;
      e.meta = meta;
      e.effective = { dynasty: meta.dynasty || '', period: meta.period || '', place: meta.place || '' };
      e.labeled = Boolean(meta.dynasty || meta.period || meta.place || meta.note || (meta.tags && meta.tags.length));
    }
  }
  for (const e of entries.values()) {
    if (!e.libraries.length && e.onDisk) {
      const id=libraryForSourcePath(e.source), rec=id&&libraryRecord(id);
      if(rec)e.libraries.push({id,label:rec.label||id,kind:rec.kind,chunks:0});
    }
    if (!e.updatedAt) e.updatedAt = e.mtime;
    e.kind = e.indexed ? (e.libraries[0] && e.libraries[0].kind === 'root' ? 'library' : 'library') : 'pending';
  }
  return [...entries.values()];
}

export async function listFiles(params) {
  const o = params || {};
  const scope = o.collection && String(o.collection) !== 'all' ? canonicalLibraryId(String(o.collection)) : 'all';
  const all = buildCatalog();
  const selectedLibrary=scope!=='all'?scope:String(o.library||o.lib||'').trim();
  if(selectedLibrary){let metas={},statuses={},index={};try{metas=readFileMetaAll(selectedLibrary);statuses=readVectorStatusAll(selectedLibrary);index=readFileIndex(selectedLibrary).files||{};}catch{}
   for(const f of all){const lib=f.libraries.find(l=>l.id===selectedLibrary);if(!lib)continue;const meta=metas[f.source]||null,info=index[f.source];
    f.meta=meta;f.effective={dynasty:meta?.dynasty||'',period:meta?.period||'',place:meta?.place||''};f.labeled=Boolean(meta&&(meta.dynasty||meta.period||meta.place||meta.note||meta.tags?.length));
    f.chunks=Number(lib.chunks)||0;f.indexed=lib.indexed??Boolean(info);f.kind=f.indexed?'library':'pending';f.vectorStatus=statuses[f.source]||null;if(info?.title)f.title=info.title;
   }
  }
  const q = String(o.q || '').trim().toLowerCase();
  const folderFilter = String(o.folder || '').trim();
  const libFilter = String(o.library || o.lib || '').trim();
  const indexedFilter = String(o.indexed || '').trim();
  const dynastyFilter = String(o.dynasty || '').trim();
  const periodFilter = String(o.period || '').trim();
  const placeFilter = String(o.place || '').trim();
  const taggedFilter = String(o.tagged || '').trim();
  const kept = all.filter((f) => {
    if (scope !== 'all' && !f.libraries.some((l) => l.id === scope)) return false;
    if (libFilter && !f.libraries.some((l) => l.id === libFilter)) return false;
    if (indexedFilter === 'yes' && !f.indexed) return false;
    if (indexedFilter === 'no' && f.indexed) return false;
    if (q && !(String(f.source).toLowerCase().includes(q) || String(f.title).toLowerCase().includes(q))) return false;
    if (folderFilter && f.folder !== folderFilter) return false;
    if (dynastyFilter && String(f.effective.dynasty) !== dynastyFilter) return false;
    if (periodFilter && String(f.effective.period) !== periodFilter) return false;
    if (placeFilter && String(f.effective.place) !== placeFilter) return false;
    if (taggedFilter === 'yes' && !f.labeled) return false;
    if (taggedFilter === 'no' && f.labeled) return false;
    return true;
  });
  const sort = String(o.sort || 'name');
  const order = String(o.order || 'asc');
  const dir = order === 'asc' ? 1 : -1;
  kept.sort((a, b) => {
    let av; let bv;
    if (sort === 'time') { av = a.updatedAt; bv = b.updatedAt; }
    else if (sort === 'chunks') { av = a.chunks; bv = b.chunks; }
    else if (sort === 'size') { av = a.size; bv = b.size; }
    else if (sort === 'dynasty' || sort === 'period' || sort === 'place') { av = String(a.effective[sort] || ''); bv = String(b.effective[sort] || ''); }
    else { av = a.source; bv = b.source; }
    if (av < bv) return -dir;
    if (av > bv) return dir;
    return 0;
  });
  const offset = Math.max(0, Number(o.offset) || 0);
  const limit = o.limit ? Math.max(1, Number(o.limit)) : 0;
  const page = limit ? kept.slice(offset, offset + limit) : kept;
  const wantGroups = o.group === undefined ? true : Boolean(o.group);
  const groups = new Map();
  if (wantGroups) {
    for (const f of page) {
      const g = groups.get(f.folder) || { folder: f.folder, fileCount: 0, chunkCount: 0, files: [] };
      g.fileCount += 1;
      g.chunkCount += f.chunks;
      g.files.push(f);
      groups.set(f.folder, g);
    }
  }
  const folderNames = [...groups.keys()].sort();
  const folders = folderNames.map((n) => groups.get(n));
  const wantFacets = o.facets === undefined ? true : Boolean(o.facets);
  const facetBy = (key) => {
    const m = new Map();
    for (const f of all) {
      let v;
      if (key === 'folder') v = f.folder;
      else if (key === 'library') { for (const l of f.libraries) m.set(l.id, (m.get(l.id) || 0) + 1); continue; }
      else v = String((f.effective && f.effective[key]) || '');
      if (!v) continue;
      m.set(v, (m.get(v) || 0) + 1);
    }
    return [...m.entries()].sort((a, b) => (a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : 0)).map(([value, count]) => ({ value, count }));
  };
  const facets = wantFacets ? {
    folder: facetBy('folder'),
    library: facetBy('library'),
    dynasty: facetBy('dynasty'),
    period: facetBy('period'),
    place: facetBy('place'),
    indexed: [
      { value: 'yes', count: all.filter((f) => f.indexed).length },
      { value: 'no', count: all.filter((f) => !f.indexed).length },
    ],
    tagged: [
      { value: 'yes', count: all.filter((f) => f.labeled).length },
      { value: 'no', count: all.filter((f) => !f.labeled).length },
    ],
  } : {};
  const filters = {};
  for (const [k, v] of Object.entries({ q, folder: folderFilter, library: libFilter, indexed: indexedFilter, dynasty: dynastyFilter, period: periodFilter, place: placeFilter, tagged: taggedFilter })) {
    if (v) filters[k] = v;
  }
  const totalChunks = kept.reduce((a, f) => a + f.chunks, 0);
  const out = page.map((f) => (o.compact ? compactEntry(f) : f));
  return {
    ok: true,
    collection: scope === 'all' ? null : scope,
    scope,
    library: scope === 'all' ? null : scope,
    fileCount: kept.length,
    totalFiles: all.length,
    total: totalChunks,
    indexedFiles: all.filter((f) => f.indexed).length,
    pendingFiles: all.filter((f) => !f.indexed).length,
    offset,
    limit,
    sort,
    order,
    folders,
    files: out,
    filters,
    facets,
    libraries: registryList().map((r) => ({ id: r.id, label: r.label, kind: r.kind, rootFolder: r.rootFolder, offline: Boolean(r.offline) })),
    dataDir: config.chromaDataDir,
  };
}

// 紧凑条目:分页加载资料仓库时用(单条 ~200 字节,13k 条 ≈ 2.5MB,避免大对象峰值)
function compactEntry(f) {
  const vs = f.vectorStatus || null;
  return {
    s: f.source, d: f.folder, t: f.title, z: f.size, m: f.mtime,
    i: f.indexed ? 1 : 0, c: f.chunks, u: f.updatedAt,
    l: f.libraries.map((x) => x.id), ls: f.libraries, od: f.onDisk,
    dy: f.effective.dynasty || '', pe: f.effective.period || '', pl: f.effective.place || '',
    g: f.labeled ? 1 : 0, v: vs ? vs.status : '',
    // 断点续传进度(partial 时前端显示"部分完成 x/y")
    vd: vs && vs.chunksDone !== undefined ? Number(vs.chunksDone) : 0,
    vt: vs?.status==='limited'?null:vs && vs.chunksTotal !== undefined ? Number(vs.chunksTotal) : 0,
    vw:vs?.warning||'',vl:vs?.chunkLimit??null,ve:vs?.totalChunksExact!==false,
  };
}

// Used by periodic discovery even when fs.watch missed the change.
export function needsIndexing(library, source, stat) {
  const indexed = readFileIndex(library).files[source];
  if (!indexed) return true;
  if (readVectorStatusAll(library)[source]?.status === 'partial') return true;
  if (stat && (Number(indexed.sourceSize) !== Number(stat.size) ||
      Math.round(Number(indexed.sourceMtime)) !== Math.round(Number(stat.mtime)))) return true;
  const discipline = getFileMeta(library, source)?.discipline || disciplineOfSource(source);
  const details = indexed.indexOptions || { title: indexed.title || path.basename(source), kind: indexed.kind || 'file', noChunk: false, preVector: false };
  return indexed.indexSignature !== indexingSignature({ ...details, discipline });
}

// ---------------------------------------------------------------- 删除

export async function deleteBySource(source, options) {
  const library = options?.collection || libraryForSourcePath(source);
  return withSourceWrite(library, source, () => deleteBySourceLocked(source, { ...options, collection: library }));
}
async function deleteBySourceLocked(source, options) {
  const library = (options && options.collection) ? canonicalLibraryId(String(options.collection)) : libraryForSourcePath(source);
  if (!library) throw noLibraryError();
  const r = await chroma.del(library, { where: { source } });
  removeManifestFile(library, source);
  removeIndexedFile(library, source);
  setVectorStatus(library, source, { status: 'pending', chunks: 0, error: '' });
  invalidateLibraryCounts();
  await flushMetadata({directory:libraryDir(library)});
  return { ok: true, deleted: r, source, library };
}

export async function deleteDocs(ids, options) {
  const library = (options && options.collection) ? canonicalLibraryId(String(options.collection)) : pickLibrary(null);
  if (!ids || !ids.length) return { ok: true, deleted: 0 };
  if (!library) throw noLibraryError();
  ids = Array.isArray(ids) ? ids.map(String) : [String(ids)];
  const found = await chroma.get(library, { ids, include: ['metadatas'] });
  const groups = new Map();
  for (let i = 0; i < (found.ids || []).length; i++) {
    const source = found.metadatas?.[i]?.source || '';
    if (!groups.has(source)) groups.set(source, []);
    groups.get(source).push(found.ids[i]);
  }
  let deleted = 0;
  for (const [source, sourceIds] of groups) {
    await withSourceWrite(library, source, async () => {
      const r = await chroma.del(library, { ids: sourceIds });
      deleted += Number(r?.deleted || 0);
      if (source) {
        removeManifestFile(library, source);
        setVectorStatus(library, source, { status: 'partial', stageFile: null, error: '部分分块已删除，需重新向量化' });
      }
    });
  }
  invalidateLibraryCounts();
  await flushMetadata({directory:libraryDir(library)});
  return { ok: true, deleted, library };
}

// ---------------------------------------------------------------- 工具

function clampTopk(topk) {
  const n = Number(topk);
  if (!Number.isFinite(n) || n < 1) return 50;
  return Math.min(Math.round(n), MAX_TOPK);
}

function filterToWhere(filter) {
  if (!filter || typeof filter !== 'string') return undefined;
  const eq = filter.match(/^([a-zA-Z_]+)\s*=\s*['"]([^'"]*)['"]$/);
  if (eq) return { [eq[1]]: eq[2] };
  const ne = filter.match(/^([a-zA-Z_]+)\s*!=\s*['"]([^'"]*)['"]$/);
  if (ne) return { [ne[1]]: { $ne: ne[2] } };
  return undefined;
}

function sidecarToResults(query, topk) {
  const sr = searchSidecar(query, Math.max(topk, 20));
  return (sr.hits || []).slice(0, topk).map((h) => ({
    id: String(h.source || ''),
    score: 1,
    vectors: {},
    library: null,
    fields: { text: h.snippet || '', source: h.source || '', title: h.title || '', kind: 'file', chunkIndex: 0, ts: 0 },
  }));
}
