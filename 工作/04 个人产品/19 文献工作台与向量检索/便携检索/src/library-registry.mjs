// ============================================================================
// 库注册表(library registry)
// ----------------------------------------------------------------------------
// 约定:一个 watch/ 顶层根文件夹 = 一个独立数据库目录
//   chroma-main/chroma-data/<库>/chroma.sqlite3
// 库 ID 就是目录名(中文根目录名,如 易藏 / 儒藏 / 国学大师);
// 侧车只认库 ID,集合名固定为 main —— 因此"两个库同名"在结构上不可能出现。
//
// registry.json 由 Node 端(本模块)拥有并写入,侧车只读它拿 ID → 目录 的映射。
// ============================================================================
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import {
  CHROMA_DATA_DIR, REGISTRY_FILE, WATCH_DIR, config,
  sanitizeName, isValidLibraryName, libraryDir, readSidecar, writeSidecar, writeSidecarLazy, flushAllSidecars,
  resetManifest, writeFileIndex, writeFileMeta, writeVectorStatus,
} from './config.mjs';

export const TEXT_EXT = new Set(['.md', '.markdown', '.txt', '.json', '.csv', '.log', '.html', '.htm', '.xml', '.yaml', '.yml']);
export function isIndexableText(file) {
  return TEXT_EXT.has(path.extname(String(file)).toLowerCase());
}

// 旧集合 ID → 新库 ID(迁移用;旧数据里的 zang01/guoxue 一律折算到中文库名)
export const LEGACY_ID_ALIAS = {
  zang01: '易藏', zang02: '儒藏', zang03: '道藏', zang04: '佛藏', zang05: '子藏',
  zang06: '史藏', zang07: '诗藏', zang08: '集藏', zang09: '医藏', zang10: '艺藏',
  guoxue: '国学大师', default: 'ljshi',
};
export function canonicalLibraryId(id) {
  const raw = String(id || '').trim();
  if (Object.hasOwn(readRegistry().libraries || {}, raw)) return raw;
  return Object.hasOwn(LEGACY_ID_ALIAS, raw) ? LEGACY_ID_ALIAS[raw] : raw;
}

// 根文件夹名 → 库标签:去掉前导序号与"-0195部"这类卷册后缀
//   01易藏-0195部 → 易藏;02儒藏-0370部 → 儒藏;国学大师 → 国学大师;tutor → tutor
export function labelFromFolder(folder) {
  const raw = String(folder || '').trim();
  let s = raw;
  const m = s.match(/^(\d+)(.+)$/);
  if (m && m[2]) s = m[2];
  s = s.replace(/-\d+部$/, '');
  s = sanitizeName(s);
  return s || sanitizeName(raw);
}

// ---------------------------------------------------------------- registry IO

export function readRegistry() {
  const raw = readSidecar(REGISTRY_FILE);
  if (raw && typeof raw === 'object' && raw.libraries) return raw;
  return { version: 2, dataDir: CHROMA_DATA_DIR, libraries: {} };
}

export function writeRegistry(reg) {
  const next = reg && typeof reg === 'object' ? reg : { version: 2, libraries: {} };
  next.version = 2;
  next.dataDir = CHROMA_DATA_DIR;
  next.updatedAt = new Date().toISOString();
  if (!next.libraries) next.libraries = {};
  legacyRecords.delete(next.libraries);
  return writeSidecar(REGISTRY_FILE, next);
}

export function libraryRecord(id) {
  const key = canonicalLibraryId(id);
  const libraries = readRegistry().libraries;
  const rec = Object.hasOwn(libraries, key) ? libraries[key] : null;
  return rec || null;
}

export function directoryFor(id) {
  const rec = libraryRecord(id);
  const name = rec?.dir || rec?.id || String(id || '');
  if (!isValidLibraryName(name)) throw new Error('invalid library directory');
  const base = fs.realpathSync(CHROMA_DATA_DIR);
  const target = path.join(base, name);
  const resolved = fs.existsSync(target) ? fs.realpathSync(target) : target;
  if (path.dirname(resolved).toLowerCase() !== base.toLowerCase()) throw new Error('library directory escapes data directory');
  return resolved;
}

export function listLibraries(options) {
  const o = options || {};
  const reg = readRegistry();
  const all = Object.values(reg.libraries || {});
  if (o.kind) return all.filter((r) => r.kind === o.kind);
  return all;
}

const importCandidates = new Map();
export function discoverImportedLibraries() {
  const known = new Set(listLibraries().map((r) => r.dir || r.id));
  const created = [];
  let entries = [];
  try { entries = fs.readdirSync(CHROMA_DATA_DIR, { withFileTypes: true }); } catch { return created; }
  for (const entry of entries) {
    const name = entry.name;
    if (!entry.isDirectory() || known.has(name) || name.startsWith('_') || !isValidLibraryName(name)) continue;
    const dir = path.join(CHROMA_DATA_DIR, name);
    if (readRegistry().deletedLibraries?.[name] || fs.existsSync(path.join(dir, '.zvec-deleted'))) continue;
    if (fs.existsSync(path.join(dir, '.importing'))) continue;
    try {
      const stat = fs.statSync(path.join(dir, 'chroma.sqlite3'));
      const stamp = stat.size + ':' + stat.mtimeMs;
      const previous = importCandidates.get(name);
      importCandidates.set(name, { stamp, at: Date.now() });
      if (previous?.stamp !== stamp || Date.now() - previous.at < 1000) continue;
      const rec = registerManualLibrary(name);
      created.push(rec.id);
      importCandidates.delete(name);
    } catch { /* Incomplete/transferring databases are retried on the next discovery. */ }
  }
  return created;
}

// ---------------------------------------------------------------- 目录扫描
function hasIndexableFile(dir) {
  // 只做广度优先的浅扫描:找到第一个可索引文本文件即返回(空的 tutor/ 不建库)
  const stack = [dir];
  let guard = 0;
  while (stack.length && guard < 200000) {
    const cur = stack.pop();
    let entries = [];
    try { entries = fs.readdirSync(cur, { withFileTypes: true }); } catch (err) { continue; }
    for (const e of entries) {
      guard += 1;
      const full = path.join(cur, e.name);
      if (e.isDirectory()) stack.push(full);
      else if (isIndexableText(e.name)) return true;
    }
  }
  return false;
}

function uniqueId(base, taken) {
  let id = base;
  let n = 2;
  while (taken.has(id) || !isValidLibraryName(id)) {
    id = base + '-' + n;
    n += 1;
    if (n > 500) return null;
  }
  return id;
}

// 注册单个根文件夹(幂等)。返回库记录。
export function registerRootLibrary(folder, options) {
  const o = options || {};
  const rawFolder = String(folder || '').trim();
  if (!rawFolder) return null;
  const reg = readRegistry();
  const existing = Object.values(reg.libraries || {}).find((r) => r.kind === 'root' && r.rootFolder === rawFolder);
  if (Object.values(reg.deletedLibraries || {}).some(r => r.rootFolder === rawFolder)) return null;
  if (existing) {
    if (existing.offline) { existing.offline = false; writeRegistry(reg); }
    return existing;
  }
  const label = labelFromFolder(rawFolder);
  const taken = new Set(Object.keys(reg.libraries || {}));
  const id = uniqueId(label || rawFolder, taken);
  if (!id) return null;
  const rec = {
    id,
    dir: id,
    kind: 'root',
    rootFolder: rawFolder,
    label: id,
    dimension: Number(o.dimension || config.embed.dimension) || 1024,
    createdAt: new Date().toISOString(),
    offline: false,
  };
  reg.libraries[id] = rec;
  writeRegistry(reg);
  try { fs.mkdirSync(path.join(CHROMA_DATA_DIR, id), { recursive: true }); } catch (err) { void err; }
  return rec;
}

// 手动库(不绑定根文件夹):供控制台「新建库」与独立写入路径使用。
export function registerManualLibrary(name, options) {
  const o = options || {};
  const safe = sanitizeName(name);
  if (!safe) throw new Error('库名称不合法');
  if (!isValidLibraryName(safe)) throw new Error('库名称是保留名或不含合法字符:' + safe);
  const reg = readRegistry();
  if (reg.libraries[safe]) {
    if (reg.libraries[safe].kind !== 'manual') throw new Error('已存在同名根文件夹库:' + safe);
    return reg.libraries[safe];
  }
  // 标签冲突:另一个库已用了同名标签(如根文件夹库),拒绝,避免界面出现两个同名库
  const clash = Object.values(reg.libraries).find((r) => r.label === safe);
  if (clash) throw new Error('已存在同名库「' + safe + '」');
  const rec = {
    id: safe,
    dir: safe,
    kind: 'manual',
    rootFolder: null,
    label: safe,
    dimension: Number(o.dimension || config.embed.dimension) || 1024,
    createdAt: new Date().toISOString(),
    offline: false,
  };
  reg.libraries[safe] = rec;
  if (reg.deletedLibraries) delete reg.deletedLibraries[safe];
  try { fs.unlinkSync(path.join(CHROMA_DATA_DIR, safe, '.zvec-deleted')); } catch (err) { if (err.code !== 'ENOENT') throw err; }
  writeRegistry(reg);
  try { fs.mkdirSync(path.join(CHROMA_DATA_DIR, safe), { recursive: true }); } catch (err) { void err; }
  return rec;
}

export function unregisterLibrary(id, options = {}) {
  const key = canonicalLibraryId(id);
  const rec = readRegistry();
  const lib = rec.libraries[key];
  if (!lib) return null;
  if (options.tombstone) {
    rec.deletedLibraries ||= {};
    const files = readSidecar(path.join(CHROMA_DATA_DIR, lib.dir || lib.id, 'files.json'))?.files || {};
    rec.deletedLibraries[key] = { id: key, dir: lib.dir || key, rootFolder: lib.kind === 'root' ? lib.rootFolder : null,
      sources: [...new Set([lib.source, ...(options.sources || Object.keys(files))].filter(Boolean))], deletedAt: new Date().toISOString() };
    if (!options.purge) fs.writeFileSync(path.join(CHROMA_DATA_DIR, lib.dir || key, '.zvec-deleted'), 'Deleted by user\n');
  }
  delete rec.libraries[key];
  writeRegistry(rec);
  return lib;
}

// 该库目录里是否真的存过东西(有非空向量库/文件清单/指纹)。
// 用于甄别"根目录已消失的幽灵库":完全空壳的可以清理,有数据的只标离线、绝不自动删。
function libraryHasData(rec) {
  try {
    const dir = path.join(CHROMA_DATA_DIR, rec.dir || rec.id);
    const db = path.join(dir, 'chroma.sqlite3');
    if (fs.existsSync(db) && fs.statSync(db).size > 220 * 1024) return true;   // 空库 schema 约 180KB
    for (const name of ['files.json', 'manifest.json', 'vector-status.json']) {
      const p = path.join(dir, name);
      const raw=readSidecar(p);
      if (raw && raw.files && Object.keys(raw.files).length) return true;
    }
  } catch (err) {
    return true;   // 判断不了就当作有数据:宁可不清理,也不误删用户资料
  }
  return false;
}

// 启动/刷新时对账:扫描 watch/ 顶层目录,自动建库;消失的根目录标 offline。
// 返回 { created:[], offline:[], pruned:[], libraries:[...] }
export function ensureLibraries(options) {
  const o = options || {};
  const watchDir = o.watchDir || WATCH_DIR;
  const before = new Set(Object.keys(readRegistry().libraries || {}));
  const created = [];
  let topDirs = [];
  try {
    topDirs = fs.readdirSync(watchDir, { withFileTypes: true })
      .filter((e) => e.isDirectory())
      .map((e) => e.name);
  } catch (err) { void err; }

  for (const folder of topDirs) {
    if (String(process.env.ZVEC_LIBRARY_PER_FILE || '0') !== '0') continue;
    const full = path.join(watchDir, folder);
    if (o.withFilesOnly === false || hasIndexableFile(full)) {
      const rec = registerRootLibrary(folder);
      if (rec && !before.has(rec.id)) created.push(rec.id);
    }
  }

  // 根目录消失 → 空壳库直接清掉,有数据的只标 offline(不删库、不删数据)
  const reg = readRegistry();
  const offline = [];
  const pruned = [];
  let changed = false;
  const dirSet = new Set(topDirs);
  const vanished = Object.values(reg.libraries || {}).filter((r) => r.kind === 'root' && r.rootFolder && !dirSet.has(r.rootFolder));
  // 判定"有没有数据"之前先把懒写刷盘:否则刚入库还没落盘的 files.json 会被漏看,
  // 导致一个真正有数据的库被误判成空壳清掉。
  if (vanished.length) { try { flushAllSidecars(); } catch (err) { void err; } }
  for (const rec of vanished) {
    if (!libraryHasData(rec)) {
      // 幽灵库:源目录不在 watch/ 下,且从没有过数据(历史测试/手动建库留下的).
      // 这类条目正是「库管理」里多出来的、看着莫名其妙的库名。
      delete reg.libraries[rec.id];
      pruned.push(rec.id);
      changed = true;
      try {
        const dir = path.join(CHROMA_DATA_DIR, rec.dir || rec.id);
        if (fs.existsSync(dir) && !fs.existsSync(path.join(dir, 'chroma.sqlite3'))) fs.rmSync(dir, { recursive: true, force: true });
      } catch (err) { void err; }
      continue;
    }
    if (!rec.offline) { rec.offline = true; changed = true; }
    offline.push(rec.id);
  }
  // 源目录又回来了 → 撤销 offline
  for (const rec of Object.values(reg.libraries || {})) {
    if (rec.kind === 'root' && rec.rootFolder && dirSet.has(rec.rootFolder) && rec.offline) { rec.offline = false; changed = true; }
  }
  // 不再为 ZVEC_COLLECTION 自动建"幽灵库":分库模式下库集合由 watch/ 顶层目录决定,
  // 旧配置里的 ljshi / default 只是历史遗留,出现在「库管理」里反而制造困惑。
  // 若该库确实已注册(有数据/手动建过),ensureLibraries 会原样保留。
  if (changed) writeRegistry(reg);

  return { created, offline, pruned, libraries: listLibraries() };
}

// 来源相对路径 → 库 ID(按 watch/ 首层目录查注册表;未注册则即时注册)
const legacyRecords = new WeakMap();
export function libraryForSource(source, options) {
  const normalized = String(source || '').replaceAll('\\', '/');
  if (Object.values(readRegistry().deletedLibraries || {}).some(r => r.rootFolder && normalized.startsWith(r.rootFolder + '/'))) return null;
  if (Object.values(readRegistry().deletedLibraries || {}).some((r) => r.sources?.includes(normalized))) return null;
  if (String(process.env.ZVEC_LIBRARY_PER_FILE || '0') !== '0') {
    const reg = readRegistry();
    const suffix = crypto.createHash('sha256').update(normalized).digest('hex').slice(0, 16);
    const base = sanitizeName(path.basename(normalized, path.extname(normalized))).slice(0, 40) || 'file';
    const id = base + '-' + suffix;
    if (reg.deletedLibraries?.[id]) return null;
    if (reg.libraries[id]?.kind === 'file' && reg.libraries[id].source === normalized) return id;
    if (!legacyRecords.has(reg.libraries)) legacyRecords.set(reg.libraries, Object.values(reg.libraries).filter((r) => r.kind !== 'file'));
    // Existing indexed sources remain in their original library until explicitly reindexed.
    const legacy = legacyRecords.get(reg.libraries).find((r) =>
      readSidecar(path.join(CHROMA_DATA_DIR, r.dir || r.id, 'files.json'))?.files?.[normalized]);
    if (legacy) return legacy.id;
    const full = path.resolve(WATCH_DIR, normalized);
    if (!full.startsWith(path.resolve(WATCH_DIR) + path.sep)) return null;
    let watchBound = false;
    try { watchBound = fs.statSync(full).isFile() && isIndexableText(full); } catch {}
    if (!watchBound && !options?.allowMissing) return null;
    if (reg.libraries[id]) throw new Error('文件库 ID 与已有库冲突:' + id);
    const rec = { id, dir: id, kind: 'file', source: normalized, rootFolder: normalized.split('/')[0],
      label: path.basename(normalized), watchBound, dimension: config.embed.dimension, createdAt: new Date().toISOString(), offline: false };
    reg.libraries[id] = rec;
    fs.mkdirSync(path.join(CHROMA_DATA_DIR, id), { recursive: true });
    reg.updatedAt = new Date().toISOString();
    writeSidecarLazy(REGISTRY_FILE, reg);
    return id;
  }
  const seg = normalized.split('/')[0] || '';
  if (!seg) return null;
  const rec = Object.values(readRegistry().libraries || {}).find((r) => r.kind === 'root' && r.rootFolder === seg);
  if (rec) return rec.id;
  // 只有"确实是 watch/ 下的目录"才建根库。以前不看类型,于是 watch/ 根目录下的
  // 单个文件(如 测试文档A.txt)会被当成一个"根文件夹"建库 —— 库名就是文件名。
  let isDir = false;
  let isLooseFile = false;
  try {
    const st = fs.statSync(path.join(WATCH_DIR, seg));
    isDir = st.isDirectory();
    isLooseFile = st.isFile();
  } catch (err) { void err; }
  if (isDir) {
    const fresh = registerRootLibrary(seg);
    if (fresh) return fresh.id;
  }
  // 散落在 watch/ 根目录的单篇资料 → 统一进「散篇」这个手动库,不再是"一篇资料一个库"。
  // 只有"这个文件真的在 watch/ 根目录"才建/用散篇:否则任意一次查询/统计调用都可能
  // 凭空多出一个空库(库管理里就会看到莫名其妙的库名)。
  if (!isLooseFile && !options?.allowMissing) return null;
  const loose = sanitizeName(process.env.ZVEC_LOOSE_LIBRARY || '散篇');
  if (loose) {
    const existing = Object.values(readRegistry().libraries || {}).find((r) => r.id === loose);
    if (existing) return existing.id;
    try { return registerManualLibrary(loose).id; } catch (err) { return loose; }
  }
  return null;
}

export function libraryForRootFolder(folder) {
  const rec = Object.values(readRegistry().libraries || {}).find((r) => r.kind === 'root' && r.rootFolder === String(folder || ''));
  return rec ? rec.id : null;
}

// 重建本库索引:
//   reindex = 保留向量,只清「入库指纹 + 文件清单」 → 扫描会按内容重新向量化
//             (块 id 由 source+title+分块文本决定,重灌是覆盖而非重复)
//   rebuild = 连向量一起丢弃(清 files.json/指纹;集合由调用方 drop 后重建)
export function resetLibraryIndex(library, options) {
  const id = canonicalLibraryId(library);
  const mode = (options && options.mode) === 'rebuild' ? 'rebuild' : 'reindex';
  resetManifest(id);
  writeFileIndex(id, { version: 2, library: id, files: {} });
  if (mode === 'rebuild') {
    writeFileMeta(id, { version: 2, library: id, files: {} });
    writeVectorStatus(id, { version: 2, library: id, files: {} });
  }
  return { ok: true, library: id, mode };
}

export default {
  TEXT_EXT, isIndexableText, LEGACY_ID_ALIAS, canonicalLibraryId, labelFromFolder,
  readRegistry, writeRegistry, libraryRecord, directoryFor, listLibraries,
  registerRootLibrary, registerManualLibrary, unregisterLibrary, ensureLibraries,
  libraryForSource, libraryForRootFolder, resetLibraryIndex,
};
