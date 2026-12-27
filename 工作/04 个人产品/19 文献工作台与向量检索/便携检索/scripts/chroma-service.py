#!/usr/bin/env python3
"""
Historia / zvec-live 的 ChromaDB 桥接服务(每个根文件夹一个独立数据库)。

一库一目录:
  <base>/<库>/chroma.sqlite3     ← 一个根文件夹一个 ChromaDB 持久化库
  <base>/registry.json           ← Node 端写入的库注册表(ID → 目录/标签)
  <base>/_cache/                 ← 非向量缓存

Node 后端(src/store.mjs)通过本服务的 HTTP API 读写;所有接口以「库 ID」寻址,
库内的集合名固定为 main(Chroma 集合名要求 ASCII),因此界面不会再出现同名库。

启动:
  python scripts/chroma-service.py --port 8010 --path E:\\向量数据库\\chroma-main\\chroma-data
端点:
  GET  /health
  GET  /libraries                    列出注册表 + 磁盘上的库及计数
  POST /libraries                    {"library","dimension"}
  POST /libraries/drop               {"library"}
  POST /upsert                       {"library","ids","embeddings","documents","metadatas"}
  POST /query                        {"library","query_embeddings","n_results","where"?}
  POST /get                          {"library","ids"?,"where"?,"limit"?,"offset"?,"include"?}
  POST /delete                       {"library","ids"?,"where"?}
  GET  /count   ?library=            /stats ?library=      /dbhealth ?library=
  POST /counts                       {"libraries":[...]}
  POST /unload                       {"library"}
  POST /shutdown
"""
import argparse
import json
import os
import re
import socket
import sys
import threading
import time
import shutil
import ctypes
import sqlite3
import gc
from pathlib import Path
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import chromadb
from chromadb.config import Settings

# ---------------------------------------------------------------- 全局状态

BASE_DIR = None            # 向量化数据根
REGISTRY_FILE = None       # registry.json
_client_lock = threading.RLock()
_operation_lock = threading.RLock()  # Native indexes share one physical RAM budget.
_inflight = 0                    # 正在处理的请求数:关库前要等它归零
_inflight_lock = threading.Lock()
_stopping = False                # 关闭流程已开始:拒绝除 /health、/shutdown 外的新请求
_clients = {}              # library -> (client, collection)
_library_locks = {}        # library -> threading.Lock (写串行化)
_counts = {}               # library -> 最近一次已知块数(避免库列表每次开 12 个库去数)
_registry_cache = {"mtime": None, "data": None, "at": 0.0}
COLLECTION_NAME = "main"   # 每个库内只有一个集合,名字固定
SAFE_DIR_RE = re.compile(r'^[^\\/:*?"<>|\x00-\x1f]+$')


def log(*a):
    print('[chroma-service]', *a, flush=True)


class MemoryBudgetError(RuntimeError):
    code = 'MEMORY_PRESSURE'


def memory_snapshot():
    total = free = used = 0
    if os.name == 'nt':
        class MemoryStatus(ctypes.Structure):
            _fields_ = [('length', ctypes.c_ulong), ('load', ctypes.c_ulong)] + [(n, ctypes.c_ulonglong) for n in
                ('total', 'free', 'page_total', 'page_free', 'virtual_total', 'virtual_free', 'extended')]
        class ProcessMemory(ctypes.Structure):
            _fields_ = [('cb', ctypes.c_ulong), ('faults', ctypes.c_ulong)] + [(n, ctypes.c_size_t) for n in
                ('peak', 'working', 'pool_peak', 'pool', 'nonpool_peak', 'nonpool', 'page', 'page_peak', 'private')]
        status = MemoryStatus(); status.length = ctypes.sizeof(status)
        if ctypes.windll.kernel32.GlobalMemoryStatusEx(ctypes.byref(status)):
            total, free = status.total, status.free
        process = ProcessMemory(); process.cb = ctypes.sizeof(process)
        kernel = ctypes.windll.kernel32
        kernel.GetCurrentProcess.restype = ctypes.c_void_p
        get_memory = ctypes.windll.psapi.GetProcessMemoryInfo
        get_memory.argtypes = [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_ulong]
        if get_memory(kernel.GetCurrentProcess(), ctypes.byref(process), process.cb):
            used = max(process.working, process.private)
    else:
        try:
            total = os.sysconf('SC_PHYS_PAGES') * os.sysconf('SC_PAGE_SIZE')
            free = os.sysconf('SC_AVPHYS_PAGES') * os.sysconf('SC_PAGE_SIZE')
        except (ValueError, OSError, AttributeError):
            pass
    mb = 1048576
    reserve = max(2048 * mb, int(total * .2))
    limit = min(3072 * mb, int(total * .125)) if total else 3072 * mb
    reserve = max(mb, int(os.environ.get('ZVEC_MEMORY_RESERVE_MB', reserve // mb)) * mb)
    limit = max(128 * mb, int(os.environ.get('ZVEC_DATABASE_MEMORY_MB', limit // mb)) * mb)
    return {'totalBytes': total, 'freeBytes': free, 'processBytes': used,
            'reserveBytes': reserve, 'limitBytes': limit,
            'ok': (not total or free >= reserve) and used < limit}


def guard_memory(additional=0):
    snapshot = memory_snapshot()
    if not snapshot['ok'] or snapshot['processBytes'] + additional > snapshot['limitBytes'] or (
            snapshot['totalBytes'] and snapshot['freeBytes'] - additional < snapshot['reserveBytes']):
        raise MemoryBudgetError('内存预算不足，向量操作已暂停，原数据库保留；请释放内存后重试')
    return snapshot


def guard_library_capacity(full, additional=0, loading=False):
    # Check before loading/rebuilding a large native index. Sampling only after
    # a query returns is too late to prevent a multi-GB allocation.
    file = os.path.join(full, 'chroma.sqlite3')
    count, dimension = 0, 1024
    if os.path.isfile(file):
        connection = sqlite3.connect(Path(file).as_uri() + '?mode=ro', uri=True, timeout=2)
        try:
            has_table = connection.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name='embeddings'").fetchone()
            if has_table:
                count = connection.execute('SELECT COUNT(*) FROM embeddings').fetchone()[0]
                row = connection.execute('SELECT dimension FROM collections LIMIT 1').fetchone()
                dimension = int(row[0] or dimension) if row else dimension
        finally:
            connection.close()
    # Conservative admission estimate, not a claimed exact native memory size.
    estimated = (count + additional) * (dimension * 4 + 4096) * 2
    state = guard_memory(estimated if loading else additional * (dimension * 4 + 4096) * 2)
    if estimated > state['limitBytes']:
        raise MemoryBudgetError('此库的预计内存需求超过向量数据库预算，已停止加载或追加；原库及全文检索保留')


def _sanitize_dir(name):
    s = str(name or '').strip()
    s = re.sub(r'[\\/:*?"<>|\x00-\x1f]', '_', s)
    s = s.strip(' .')
    return s[:60]


def read_registry():
    """registry.json(ID → dir/label)带 mtime 缓存;读不到时返回空表。"""
    now = time.time()
    try:
        st = os.stat(REGISTRY_FILE)
        key = (st.st_mtime, st.st_size)
    except OSError:
        return _registry_cache['data'] or {}
    if _registry_cache["data"] is not None and _registry_cache["mtime"] == key and now - _registry_cache["at"] < 1.0:
        return _registry_cache["data"]
    data = {}
    try:
        with open(REGISTRY_FILE, 'r', encoding='utf-8') as f:
            raw = json.load(f)
        if isinstance(raw, dict) and isinstance(raw.get('libraries'), dict):
            data = raw['libraries']
    except Exception as e:
        log('registry read failed:', str(e)[:120])
        return _registry_cache['data'] or {}
    _registry_cache.update({"mtime": key, "data": data, "at": now})
    return data


def resolve_dir(library):
    """库 ID → 目录名(必须在 base 之内,防目录穿越)。"""
    name = str(library or '').strip()
    if not name:
        raise ValueError('library name required')
    reg = read_registry()
    rec = reg.get(name) if isinstance(reg, dict) else None
    cand = ''
    if isinstance(rec, dict):
        cand = str(rec.get('dir') or rec.get('id') or '')
    if not cand:
        cand = _sanitize_dir(name)
    if not cand or cand in ('.', '..') or not SAFE_DIR_RE.match(cand) or cand.startswith('_'):
        raise ValueError('invalid library directory: ' + str(name))
    if cand.lower().endswith('.json'):
        raise ValueError('reserved library directory: ' + str(name))
    full = os.path.realpath(os.path.join(BASE_DIR, cand))
    base = os.path.realpath(BASE_DIR)
    if full != base and not full.startswith(base + os.sep):
        raise ValueError('library directory escapes data dir: ' + str(name))
    return cand, full


def db_exists(library):
    """该库是否已有实际的 ChromaDB 文件(列表/计数不隐式建库)。"""
    try:
        _dir, full = resolve_dir(library)
    except ValueError:
        return False
    return os.path.exists(os.path.join(full, 'chroma.sqlite3'))


def count_of(library, cached_only=False):
    try:
        with library_lock(library):
            return _count_of(library, cached_only)
    finally:
        trim_clients(library)


def _count_of(library, cached_only=False):
    """库内块数。cached_only=True 时只用缓存(列表接口用,避免每次开 12 个库)。"""
    if cached_only and library in _counts:
        return _counts[library]
    if not db_exists(library):
        _counts[library] = 0
        return 0
    try:
        _client, coll = open_library(library, create=False)
    except Exception as e:
        log('count open failed for', library, '->', str(e)[:120])
        return _counts.get(library)
    if coll is None:
        _counts[library] = 0
        return 0
    # 写入期间 HNSW 可能正在回填/压缩,count() 会短暂报 "Error loading hnsw index"。
    # 这里必须兜住:单个库计数失败不能把整个 /counts、/libraries 响应打成 500,
    # 否则网页上的库列表会整块消失(旧实现就是这样"时好时坏")。
    try:
        n = with_retry(lambda c=coll: c.count(), retries=3, wait=0.4)
    except Exception as e:
        log('count failed for', library, '->', str(e)[:120])
        return _counts.get(library)
    if isinstance(n, int):
        _counts[library] = n
    return n


def library_lock(library):
    with _client_lock:
        lock = _library_locks.get(library)
        if lock is None:
            lock = threading.RLock()
            _library_locks[library] = lock
        return lock


def make_client(full_path):
    os.makedirs(full_path, exist_ok=True)
    settings = Settings(anonymized_telemetry=False, is_persistent=True, persist_directory=full_path)
    return chromadb.PersistentClient(path=full_path, settings=settings)


def open_library(library, create=True):
    # Opening twice can close the shared Rust system used by the first client.
    # Keep the lock for the entire open; other libraries remain independent.
    with library_lock(library):
        with _client_lock:
            cached = _clients.get(library)
        if cached is not None:
            guard_memory()
            return cached
        if not create and not db_exists(library):
            return (None, None)
        _dir, full = resolve_dir(library)
        trim_clients(library, reserve=1)
        guard_library_capacity(full, loading=True)
        client = make_client(full)
        coll = get_or_create_main(client, library)
        with _client_lock:
            _clients[library] = (client, coll)
        return (client, coll)


def get_or_create_main(client, library):
    # embedding_function=None:嵌入在 Node 端(BGE-M3)完成,这里不加载任何本地模型
    try:
        return client.get_or_create_collection(
            COLLECTION_NAME, metadata={"hnsw:space": "cosine"}, embedding_function=None)
    except TypeError:
        # 个别版本不接受 embedding_function=None
        return client.get_or_create_collection(COLLECTION_NAME, metadata={"hnsw:space": "cosine"})


def close_library(library, forget_count=False):
    with library_lock(library):
        return _close_library(library, forget_count)


def _close_library(library, forget_count=False):
    with _client_lock:
        entry = _clients.pop(library, None)
        if forget_count:
            _counts.pop(library, None)
    if not entry:
        return False
    client, _coll = entry
    try:
        client.close()
    except Exception as e:
        log('client.close failed for', library, '->', str(e)[:120])
    return True


def close_all():
    for lib in list(_clients.keys()):
        close_library(lib, forget_count=True)


# ---------------------------------------------------------------- 假 pickle 清理(无损恢复)

UUID_RE = re.compile(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$', re.I)


def remove_fake_pickles(library):
    """删除该库所有 HNSW 段目录下的 index_metadata.pickle。

    ChromaDB 1.5.9 在本环境走 Rust bindings(未装 hnswlib):索引本体只活在侧车
    进程内存里,落盘只会写 index_metadata.pickle(每 ≥hnsw:sync_threshold 条触发
    _persist),而从不写 index_*.bin。于是侧车重启后 Rust 绑定读到 pickle 就以为
    索引已持久化,去找不存在的 bin → "Error loading hnsw index" —— 以前被自愈
    逻辑误判为"损坏",结果丢弃重建、整库重灌。其实向量一直都在 sqlite
    (embeddings 表,含 embedding_id/seq_id),删掉假 pickle 后启动会从 sqlite
    回填内存 HNSW,数秒内无损恢复(实测 30k 条 6s,query 正常)。
    只删 UUID 段目录下的 pickle,跳过 _broken-*/_cache 等。返回删除的文件数。"""
    try:
        _dir, full = resolve_dir(library)
    except ValueError:
        return 0
    if not os.path.isdir(full):
        return 0
    removed = 0
    try:
        for name in sorted(os.listdir(full)):
            if name.startswith('_') or not UUID_RE.match(name):
                continue
            pk = os.path.join(full, name, 'index_metadata.pickle')
            try:
                if os.path.isfile(pk):
                    os.remove(pk)
                    removed += 1
                    log('removed fake pickle:', pk)
            except OSError as e:
                log('remove pickle failed for', pk, '->', str(e)[:120])
    except OSError as e:
        log('list library dir failed for', library, '->', str(e)[:120])
    return removed


# ---------------------------------------------------------------- 重试(应对 HNSW 回填)

def with_retry(fn, retries=6, wait=1.5):
    """ChromaDB 后台 HNSW 回填时读会报 'hnsw' 错误:等待回填追上后重试。"""
    last = None
    for _ in range(retries):
        try:
            return fn()
        except Exception as e:
            last = e
            msg = str(e)
            if 'hnsw' in msg.lower() or 'compactor' in msg.lower() or 'backfill' in msg.lower():
                time.sleep(wait)
                continue
            raise
    raise last


# ---------------------------------------------------------------- 路由处理

def param(body, *names):
    for n in names:
        if isinstance(body, dict) and body.get(n) not in (None, ''):
            return body.get(n)
    return None


_last_used = {}
MAX_OPEN_LIBRARIES = max(1, int(os.environ.get('ZVEC_MAX_OPEN_LIBRARIES', '1')))


def trim_clients(current=None, reserve=0):
    with _client_lock:
        victims = sorted((lib for lib in _clients if lib != current), key=lambda lib: _last_used.get(lib, 0))
    for lib in victims:
        with _client_lock:
            if len(_clients) <= max(0, MAX_OPEN_LIBRARIES - reserve):
                break
        lock = library_lock(lib)
        if not lock.acquire(blocking=False):
            continue  # Never close a library with an active query/write.
        try:
            close_library(lib)
            _last_used.pop(lib, None)
        finally:
            lock.release()


def dispatch(method, path, body):
    if path in ('/health', '/shutdown'):
        return _dispatch(method, path, body)
    if path == '/memory/relieve':
        if not _operation_lock.acquire(blocking=False):
            return {'ok': True, 'busy': True, 'memory': memory_snapshot()}
        try:
            close_all(); gc.collect()
            return {'ok': True, 'busy': False, 'memory': memory_snapshot()}
        finally:
            _operation_lock.release()
    with _operation_lock:
        return dispatch_serial(method, path, body)


def dispatch_serial(method, path, body):
    library = param(body, 'library', 'name', 'collection', 'c')
    if library:
        try:
            with library_lock(library):
                result = _dispatch(method, path, body)
                with _client_lock:
                    _last_used[library] = time.monotonic()
                return result
        finally:
            trim_clients(library)
    try:
        return _dispatch(method, path, body)
    finally:
        trim_clients()


def _dispatch(method, path, body):
    if path == '/checkpoint' and method == 'POST':
        library = param(body, 'library')
        _dir, full = resolve_dir(library)
        backup_root = os.path.realpath(os.path.join(BASE_DIR, '..', 'backups', library))
        destination = os.path.realpath(str(body.get('destination') or ''))
        if not destination.startswith(backup_root + os.sep) or not os.path.basename(destination).startswith('cp-'):
            raise ValueError('invalid checkpoint destination')
        n = count_of(library)
        close_library(library)
        def ignore(directory, names):
            return [name for name in names if name.startswith(('_broken-', '_corrupt-')) or name.endswith(('.journal', '.tmp'))]
        shutil.copytree(full, destination, ignore=ignore)
        return {'ok': True, 'count': n, 'destination': destination}
    if path == '/replace-source' and method == 'POST':
        library = param(body, 'library')
        source = param(body, 'source')
        _dir, full = resolve_dir(library)
        stage_root = os.path.realpath(os.path.join(full, '_staging'))
        stage_file = os.path.realpath(str(body.get('stageFile') or ''))
        if not source or not stage_file.startswith(stage_root + os.sep):
            raise ValueError('invalid source staging file')
        # Validate the complete durable stage before touching the live collection.
        staged_ids = []
        with open(stage_file, encoding='utf-8') as stream:
            for line in stream:
                batch = json.loads(line)
                ids = batch.get('ids') or []
                if not ids or any(m.get('source') != source for m in batch.get('metadatas', [])):
                    raise ValueError('invalid staged source')
                if any(len(batch.get(key) or []) != len(ids) for key in ('embeddings', 'documents', 'metadatas')):
                    raise ValueError('incomplete staged batch')
                staged_ids.extend(ids)
        if not staged_ids or len(staged_ids) != len(set(staged_ids)):
            raise ValueError('empty or duplicate staged ids')
        client, coll = open_library(library, create=True)
        staged_set = set(staged_ids)
        existing_ids = set(coll.get(where={'source': source}, include=['metadatas'])['ids'])
        guard_library_capacity(full, additional=len(staged_set - existing_ids))
        old_ids = list(existing_ids - staged_set)
        try:
            # A lost response/crash after publishing must not rewrite or roll back the live revision.
            if not staged_set.issubset(existing_ids):
                with open(stage_file, encoding='utf-8') as stream:
                    for line in stream:
                        batch = json.loads(line)
                        guard_memory()
                        coll.upsert(ids=batch['ids'], embeddings=batch['embeddings'],
                                    documents=batch['documents'], metadatas=batch['metadatas'])
        except Exception:
            # Revision IDs are disjoint from the old version, so rollback cannot delete it.
            try:
                coll.delete(ids=staged_ids)
            except Exception as rollback_error:
                log('stage rollback failed:', str(rollback_error)[:200])
            raise
        cleanup_error = None
        if old_ids:
            try:
                coll.delete(ids=old_ids)
            except Exception as error:
                # New data is fully written; retain it and report cleanup for retry.
                cleanup_error = str(error)[:300]
        _counts[library] = coll.count()
        return {'ok': True, 'inserted': len(staged_ids), 'count': _counts[library], 'cleanupError': cleanup_error}
    if path == '/health' and method in ('GET', 'POST'):
        with _client_lock:
            opened = sorted(_clients.keys())
        return {'ok': True, 'pid': os.getpid(), 'dataDir': BASE_DIR,
                'collection': COLLECTION_NAME, 'openLibraries': opened, 'memory': memory_snapshot()}
    if path == '/libraries' and method == 'GET':
        return {'ok': True, 'dataDir': BASE_DIR, 'items': list_libraries()}
    if path == '/libraries' and method == 'POST':
        library = param(body, 'library', 'name', 'collection')
        client, coll = open_library(library, create=True)
        n = with_retry(lambda: coll.count())
        if isinstance(n, int):
            _counts[library] = n
        return {'ok': True, 'library': library, 'count': n}
    if path in ('/libraries/drop', '/drop') and method == 'POST':
        library = param(body, 'library', 'name', 'collection')
        _dir, full = resolve_dir(library)
        if not db_exists(library):
            close_library(library, forget_count=True)
            return {'ok': True, 'dropped': library, 'dir': full, 'note': 'database not present'}
        try:
            client, _coll = open_library(library, create=False)
            if client is not None:
                client.delete_collection(COLLECTION_NAME)
        except Exception as e:
            log('drop failed for', library, '->', str(e)[:160])
        close_library(library, forget_count=True)
        _counts[library] = 0
        return {'ok': True, 'dropped': library, 'dir': full}
    if path == '/unload' and method == 'POST':
        library = param(body, 'library', 'name', 'collection')
        return {'ok': True, 'unloaded': library, 'closed': close_library(library, forget_count=True)}
    if path == '/recover' and method == 'POST':
        # 无损恢复:Rust 绑定从不写 index_*.bin,index_metadata.pickle 是"假持久化"标记。
        # 删掉该库所有 VECTOR 段目录里的 pickle,重开时会从 sqlite 回填内存 HNSW。
        library = param(body, 'library', 'name', 'collection')
        try:
            dim = int(param(body, 'dim', 'dimension') or 0)
        except Exception:
            dim = 0
        removed = 0
        try:
            if not db_exists(library):
                return {'ok': True, 'library': library, 'recovered': False, 'removed': 0, 'count': 0, 'probed': False, 'note': 'database not present'}
            close_library(library, forget_count=True)
            removed = remove_fake_pickles(library)
            client, coll = open_library(library, create=False)
            if coll is None:
                return {'ok': True, 'library': library, 'recovered': False, 'removed': removed, 'count': 0, 'probed': False}
            n = with_retry(lambda: coll.count(), retries=3, wait=0.5)
            probed = False
            if int(n or 0) > 0:
                # ANN 查一次:强制加载 HNSW 段并验证可检索(恢复后的库 get(embeddings)
                # 会报 "Error finding id",所以这里只用 query 当探测)。
                if dim > 0:
                    with_retry(lambda: coll.query(query_embeddings=[[0.0] * dim], n_results=1), retries=2, wait=0.4)
                    with_retry(lambda: coll.count(), retries=1, wait=0.3)
                probed = True
            if isinstance(n, int):
                _counts[library] = n
            return {'ok': True, 'library': library, 'recovered': removed > 0 and probed and int(n or 0) > 0,
                    'removed': removed, 'count': n, 'probed': probed}
        except Exception as e:
            msg = str(e)
            corrupt = bool(re.search(r'hnsw|backfill|compactor|segment|corrupt', msg, re.I))
            return {'ok': False, 'library': library, 'recovered': False, 'removed': removed,
                    'corrupt': corrupt, 'error': msg[:300]}
    if path == '/shutdown' and method == 'POST':
        threading.Thread(target=do_shutdown, daemon=True).start()
        return {'ok': True, 'message': 'shutting down'}
    if path == '/use' and method == 'POST':
        library = param(body, 'library', 'name', 'collection')
        client, coll = open_library(library, create=True)
        return {'ok': True, 'library': library, 'open': True, 'count': with_retry(lambda: coll.count())}
    if path == '/upsert' and method == 'POST':
        library = param(body, 'library', 'collection')
        ids = body.get('ids') or []
        if not ids:
            return {'ok': True, 'inserted': 0, 'count': 0}
        client, coll = open_library(library, create=True)
        lock = library_lock(library)
        with lock:
            _dir, full = resolve_dir(library)
            guard_library_capacity(full, additional=len(ids))
            coll.upsert(
                ids=ids,
                embeddings=body.get('embeddings'),
                documents=body.get('documents') or [None] * len(ids),
                metadatas=body.get('metadatas') or [None] * len(ids),
            )
        n = with_retry(lambda: coll.count())
        if isinstance(n, int):
            _counts[library] = n
        return {'ok': True, 'inserted': len(ids), 'count': n}
    if path == '/query' and method == 'POST':
        library = param(body, 'library', 'collection')
        client, coll = open_library(library, create=False)
        if coll is None:
            return {'ok': True, 'ids': [], 'documents': [], 'metadatas': [], 'distances': [],
                    'note': 'library database not created yet'}
        n = max(1, min(int(body.get('n_results') or 10), 500))
        where = body.get('where')
        res = with_retry(lambda: coll.query(
            query_embeddings=body.get('query_embeddings') or [],
            n_results=n,
            where=where if where else None,
            include=body.get('include') or ['documents', 'metadatas', 'distances'],
        ))
        return {'ok': True, **res}
    if path == '/get' and method == 'POST':
        library = param(body, 'library', 'collection')
        client, coll = open_library(library, create=False)
        if coll is None:
            return {'ok': True, 'ids': [], 'documents': [], 'metadatas': [], 'embeddings': [],
                    'note': 'library database not created yet'}
        kwargs = {'include': body.get('include') or ['documents', 'metadatas', 'embeddings']}
        if body.get('ids'): kwargs['ids'] = body.get('ids')
        if body.get('where'): kwargs['where'] = body.get('where')
        if body.get('where_document'): kwargs['where_document'] = body.get('where_document')
        if body.get('limit'): kwargs['limit'] = int(body.get('limit'))
        if body.get('offset'): kwargs['offset'] = int(body.get('offset'))
        res = with_retry(lambda: coll.get(**kwargs))
        return {'ok': True, **res}
    if path == '/delete' and method == 'POST':
        library = param(body, 'library', 'collection')
        client, coll = open_library(library, create=False)
        if coll is None:
            return {'ok': True, 'deleted': 0}
        kwargs = {}
        if body.get('ids'): kwargs['ids'] = body.get('ids')
        if body.get('where'): kwargs['where'] = body.get('where')
        if not kwargs:
            return {'ok': True, 'deleted': 0}
        lock = library_lock(library)
        with lock:
            coll.delete(**kwargs)
        n = with_retry(lambda: coll.count())
        if isinstance(n, int):
            _counts[library] = n
        return {'ok': True, 'count': n}
    if path == '/count' and method == 'GET':
        library = param(body, 'library', 'collection', 'c')
        return {'ok': True, 'count': count_of(library), 'library': library}
    if path == '/stats' and method == 'GET':
        library = param(body, 'library', 'collection', 'c')
        _dir, full = resolve_dir(library)
        if not db_exists(library):
            return {'ok': True, 'library': library, 'name': COLLECTION_NAME, 'dir': full, 'count': 0, 'dimension': 'unknown'}
        client, coll = open_library(library, create=False)
        return {'ok': True, 'library': library, 'name': coll.name, 'dir': full,
                'count': with_retry(lambda: coll.count()),
                'dimension': (coll.metadata or {}).get('dimension') or 'unknown'}
    if path == '/dbhealth' and method == 'GET':
        library = param(body, 'library', 'collection', 'c')
        # dim>0 时做"真读真写"探测:count() 只看元数据,索引(HNSW 段)坏了它照样返回成功——
        # 这正是"日志说数据库健康、实际每次入库都 Error loading hnsw index"的原因。
        try:
            dim = int(param(body, 'dim', 'dimension') or 0)
        except Exception:
            dim = 0
        try:
            if not db_exists(library):
                return {'ok': True, 'library': library, 'count': 0, 'created': False, 'probed': False}
            client, coll = open_library(library, create=False)
            n = with_retry(lambda: coll.count(), retries=2, wait=0.5)
            probed = False
            if int(n or 0) > 0:
                # 读:ANN 查一次强制加载/重建 HNSW 段(有 dim 时)。注意不要用
                # get(include=['embeddings']) 当探测:恢复后的库(无 pickle,从 sqlite
                # 回填)上它反而报 "Error finding id",count/query 才正常。
                if dim > 0:
                    with_retry(lambda: coll.query(query_embeddings=[[0.0] * dim], n_results=1), retries=1, wait=0.4)
                    with_retry(lambda: coll.count(), retries=1, wait=0.3)
                probed = True
            elif dim > 0:
                # 空库(刚重建完最需要):写一条探针再查回来,确认"能写能读"
                with_retry(lambda: coll.upsert(ids=['__zvec_probe__'], embeddings=[[0.0] * dim], documents=['probe']), retries=1, wait=0.4)
                with_retry(lambda: coll.query(query_embeddings=[[0.0] * dim], n_results=1), retries=1, wait=0.4)
                try:
                    coll.delete(ids=['__zvec_probe__'])
                    with_retry(lambda: coll.count(), retries=1, wait=0.3)
                except Exception as _e:
                    log('probe cleanup failed for', library, '->', str(_e)[:120])
                probed = True
            return {'ok': True, 'library': library, 'count': n, 'probed': probed}
        except Exception as e:
            msg = str(e)
            corrupt = bool(re.search(r'hnsw|backfill|compactor|segment|corrupt', msg, re.I))
            return {'ok': False, 'library': library, 'corrupt': corrupt, 'error': msg[:300]}
    if path == '/counts' and method == 'POST':
        libs = body.get('libraries') or []
        out = {}
        for lib in libs:
            # 已经数过就直接给缓存值:扫描写入期间"库管理"仍要秒开,不能为了精确计数
            # 去和正在写的 HNSW 抢锁。未缓存/失败时 count_of 内部兜底,绝不整块报错。
            try:
                out[str(lib)] = count_of(str(lib), cached_only=True)
            except Exception as e:
                out[str(lib)] = _counts.get(str(lib))
                log('counts entry failed for', lib, '->', str(e)[:100])
        return {'ok': True, 'counts': out, 'cached': True}
    return None


def list_libraries():
    """注册表 + 磁盘上的库目录,带上计数(单个库打不开不影响整体)。"""
    reg = read_registry()
    seen = {}
    for lib, rec in (reg.items() if isinstance(reg, dict) else []):
        directory = ''
        if isinstance(rec, dict):
            directory = str(rec.get('dir') or rec.get('id') or lib)
        seen[str(lib)] = {'id': str(lib), 'dir': directory or str(lib),
                          'label': (rec.get('label') if isinstance(rec, dict) else None) or str(lib),
                          'kind': (rec.get('kind') if isinstance(rec, dict) else 'manual') or 'manual',
                          'rootFolder': (rec.get('rootFolder') if isinstance(rec, dict) else None),
                          'offline': bool(rec.get('offline')) if isinstance(rec, dict) else False}
    try:
        for entry in os.listdir(BASE_DIR):
            full = os.path.join(BASE_DIR, entry)
            if not os.path.isdir(full) or entry.startswith('_'):
                continue
            if entry not in seen:
                seen[entry] = {'id': entry, 'dir': entry, 'label': entry, 'kind': 'manual',
                               'rootFolder': None, 'offline': False}
    except OSError:
        pass
    items = []
    for lib, rec in seen.items():
        entry = dict(rec)
        try:
            entry['count'] = count_of(lib)
        except Exception as e:
            entry['count'] = _counts.get(lib)
            log('libraries count failed for', lib, '->', str(e)[:100])
        entry['open'] = lib in _clients
        entry['created'] = db_exists(lib)
        items.append(entry)
    items.sort(key=lambda x: x['id'])
    return items


# ---------------------------------------------------------------- JSON 序列化(numpy → list)

def to_jsonable(o):
    """把 numpy 数组/标量等转成可 JSON 序列化的 Python 类型"""
    if isinstance(o, dict):
        return {k: to_jsonable(v) for k, v in o.items()}
    if isinstance(o, (list, tuple)):
        return [to_jsonable(x) for x in o]
    if hasattr(o, 'tolist'):  # numpy ndarray
        try:
            return o.tolist()
        except Exception:
            return list(o)
    if hasattr(o, 'item'):  # numpy 标量
        try:
            return o.item()
        except Exception:
            return o
    return o


# ---------------------------------------------------------------- HTTP server

class ExclusiveHTTPServer(ThreadingHTTPServer):
    """单实例护栏用的 HTTP server。

    关键点:Windows 上 SO_REUSEADDR 允许【抢占】已被监听的端口(与 Unix 语义相反),
    Python 的 HTTPServer 默认 allow_reuse_address=1 —— 于是"第二个侧车"能成功绑定
    同一端口,两个进程并发写同一份 HNSW 索引,数据损坏就是这么来的。
    这里在 Windows 上用 SO_EXCLUSIVEADDRUSE 保证第二个实例必定绑定失败。
    """
    allow_reuse_address = False
    daemon_threads = True
    request_queue_size = 128

    def server_bind(self):
        try:
            if os.name == 'nt':
                self.socket.setsockopt(socket.SOL_SOCKET, socket.SO_EXCLUSIVEADDRUSE, 1)
            else:
                self.socket.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        except OSError:
            pass
        ThreadingHTTPServer.server_bind(self)


class Handler(BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'
    timeout = 60

    def log_message(self, *a):
        pass

    def _read(self):
        n = int(self.headers.get('Content-Length', 0) or 0)
        if n < 0 or n > 16 * 1048576:
            self.close_connection = True
            raise ValueError('请求体超过16MB限制，请拆分写入')
        if not n:
            return {}
        try:
            return json.loads(self.rfile.read(n).decode('utf-8'))
        except Exception:
            return {}

    def _send(self, code, obj):
        data = json.dumps(to_jsonable(obj), ensure_ascii=False).encode('utf-8')
        try:
            self.send_response(code)
            self.send_header('Content-Type', 'application/json; charset=utf-8')
            self.send_header('Content-Length', str(len(data)))
            self.end_headers()
            self.wfile.write(data)
            self.wfile.flush()
        except (ConnectionAbortedError, BrokenPipeError, ConnectionResetError, OSError):
            pass  # 客户端中止连接:不影响其它线程/进程

    def handle_one_request(self):
        # 抑制单个请求异常,避免拖垮整个服务
        try:
            super().handle_one_request()
        except (ConnectionAbortedError, BrokenPipeError, ConnectionResetError):
            pass
        except Exception as e:
            log('request error:', str(e)[:200])

    def do_GET(self):
        global _inflight
        with _inflight_lock:
            _inflight += 1
        try:
            from urllib.parse import urlparse, parse_qs
            parsed = urlparse(self.path)
            # 关闭期间只放行 /health 与 /shutdown(监督器需要它们),其余立即 503,
            # 免得新请求堆积进压实阻塞里、把 inflight 拖到不归零。
            if _stopping and parsed.path not in ('/health', '/shutdown'):
                self._send(503, {'ok': False, 'error': 'shutting down'})
                return
            q = {k: v[0] for k, v in parse_qs(parsed.query).items()}
            r = dispatch('GET', parsed.path, q)
            self._send(200, r if r is not None else {'ok': False, 'error': 'not found'})
        except Exception as e:
            self._send(503 if isinstance(e, MemoryBudgetError) else 500, {'ok': False, 'error': str(e)[:400], 'code': getattr(e, 'code', 'ERROR')})
        finally:
            with _inflight_lock:
                _inflight -= 1

    def do_POST(self):
        global _inflight
        with _inflight_lock:
            _inflight += 1
        try:
            from urllib.parse import urlparse
            parsed = urlparse(self.path)
            # 关闭期间只放行 /health 与 /shutdown,其余立即 503(不进入 dispatch,
            # 不堆积进压缩阻塞);finally 里照常递减 _inflight。
            if _stopping and parsed.path not in ('/health', '/shutdown'):
                self._send(503, {'ok': False, 'error': 'shutting down'})
                return
            body = self._read()
            r = dispatch('POST', parsed.path, body)
            self._send(200, r if r is not None else {'ok': False, 'error': 'not found'})
        except Exception as e:
            self._send(503 if isinstance(e, MemoryBudgetError) else 500, {'ok': False, 'error': str(e)[:400], 'code': getattr(e, 'code', 'ERROR')})
        finally:
            with _inflight_lock:
                _inflight -= 1


def do_shutdown():
    global _stopping
    _stopping = True
    log('shutdown requested: closing', len(_clients), 'libraries')
    # 等"在飞的请求"跑完再 close:正在 upsert 时 close() 会和写撞车,
    # 留下读不动的 HNSW 段(下次启动 Error loading hnsw index,只能丢索引重灌)。
    # 大索引上 ChromaDB 的同步压实/回填会阻塞 GIL 数十分钟,期间 upsert handler
    # 卡在 chroma 内部、inflight 迟迟不归零:等待窗口必须盖住它,绝不能因为
    # "等太久"而打断压实(昨夜强杀打断压实重写 → 旧删新未落 → 46 万条向量丢失)。
    t0 = time.time()
    deadline = t0 + 300.0
    last_log = t0 - 10.0
    while True:
        with _inflight_lock:
            n = _inflight
        if n <= 0:
            break  # 无在飞请求:立即进入 settle(快速路径,不拖慢正常优雅停止)
        now = time.time()
        if now >= deadline:
            log('CRITICAL shutdown: 等待在飞请求超时 300s,仍有 %d 个,按尽力而为继续' % n)
            break
        if now - last_log >= 10.0:
            log('shutdown: 等待在飞请求 %d 个(可能正在压缩/回填)…' % n)
            last_log = now
        time.sleep(0.5)
    # 再给 ChromaDB 的后台压缩/回填一点时间落定(它和最后一次 upsert 异步进行)
    time.sleep(float(os.environ.get('ZVEC_SIDECAR_SETTLE_SECONDS', '5')))
    # 先关库(释放 sqlite/HNSW 句柄),再清各库的假 index_metadata.pickle ——
    # Rust 绑定从不写 index_*.bin,留着 pickle 下次启动就报 Error loading hnsw index
    # → 被误判成损坏 → 丢库重灌。先 close 后删,避免 Windows 文件锁导致删除失败。
    libs = list(_clients.keys())
    close_all()
    for lib in libs:
        try:
            remove_fake_pickles(lib)
        except Exception as e:
            log('shutdown remove_fake_pickles failed for', lib, '->', str(e)[:120])
    log('bye')
    os._exit(0)


def main():
    global BASE_DIR, REGISTRY_FILE
    ap = argparse.ArgumentParser()
    ap.add_argument('--port', type=int, default=int(os.environ.get('ZVEC_CHROMA_SERVICE_PORT', '8010')))
    ap.add_argument('--host', default='127.0.0.1')
    ap.add_argument('--path', default=os.environ.get('ZVEC_CHROMA_DATA_DIR') or
                    os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), '..', 'chroma-data'))
    args = ap.parse_args()
    BASE_DIR = os.path.realpath(args.path)
    REGISTRY_FILE = os.path.join(BASE_DIR, 'registry.json')
    os.makedirs(BASE_DIR, exist_ok=True)
    os.makedirs(os.path.join(BASE_DIR, '_cache'), exist_ok=True)

    # 单实例护栏:先把监听端口占住,再打开任何数据库。
    # 老实现是 bind→close→开库→listen,开库耗时可达数秒,期间第二个实例能穿过检查,
    # 于是两个侧车并发写同一份 HNSW 索引 —— 反复出现的数据损坏就是这么来的。
    try:
        httpd = ExclusiveHTTPServer((args.host, args.port), Handler)
    except OSError as e:
        log('端口 %d 已被占用,本实例退出(防止双侧车并发写损坏): %s' % (args.port, e))
        return 2
    log('ready on http://%s:%d (path=%s)' % (args.host, args.port, BASE_DIR))
    # 顺手清掉历次"丢弃索引重建"留下的孤立段目录(只删 sqlite 里没登记的,读不出来就跳过)。
    if os.environ.get('ZVEC_PRUNE_ORPHANS', '1') != '0':
        try:
            import importlib.util as _ilu
            _spec = _ilu.spec_from_file_location(
                'prune_orphan_segments',
                os.path.join(os.path.dirname(os.path.abspath(__file__)), 'prune-orphan-segments.py'))
            _mod = _ilu.module_from_spec(_spec)
            _spec.loader.exec_module(_mod)
            for _name in sorted(os.listdir(BASE_DIR)):
                _d = os.path.join(BASE_DIR, _name)
                if _name.startswith('_') or not os.path.isdir(_d):
                    continue
                _removed, _freed, _notes = _mod.prune_library(_d)
                for _n in _notes:
                    if '已删除' in _n:
                        log('[prune] %s: %s' % (_name, _n))
        except Exception as _e:
            log('[prune] 跳过(%s)' % _e)
    # 启动前置:预删"假 pickle"。本环境 ChromaDB 走 Rust bindings(未装 hnswlib),
    # 索引本体只活在内存,落盘只写 index_metadata.pickle 从不写 index_*.bin,
    # 于是重启后 Rust 绑定读到 pickle 找 bin → "Error loading hnsw index"。
    # 开机即删:首个 open 直接从 sqlite 回填内存 HNSW(30k 条约 6s,无损),
    # 把「重启 → 探测失败 → 自愈」的循环消灭在第一次 open 之前。
    try:
        for _name in sorted(os.listdir(BASE_DIR)):
            if _name.startswith('_') or not os.path.isdir(os.path.join(BASE_DIR, _name)):
                continue
            _n = remove_fake_pickles(_name)
            if _n:
                log('[boot] %s: 预删 %d 个假 pickle(重启后从 sqlite 回填)' % (_name, _n))
    except Exception as _e:
        log('[boot] 预删假 pickle 跳过(%s)' % _e)
    try:
        httpd.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        close_all()
    return 0


if __name__ == '__main__':
    sys.exit(main())
