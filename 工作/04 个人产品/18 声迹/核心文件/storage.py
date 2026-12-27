"""Library catalogue and append-only transcript snapshots. Media files are immutable."""
import hashlib
import json
import math
from pathlib import Path
import re
import sqlite3
import time
import uuid


class Conflict(ValueError):
    pass


def raw_segments(items):
    if not isinstance(items, list) or len(items) > 50000:
        raise ValueError('转写段落数量无效')
    out, previous = [], -1
    for s in items:
        start, end = float(s['start']), float(s['end'])
        if not (0 <= start <= end < 1e8) or start < previous:
            raise ValueError('时间戳无效或顺序错误')
        previous = start
        if not isinstance(s.get('text'), str) or len(s['text']) > 20000:
            raise ValueError('段落文字无效或过长')
        row = dict(start=start, end=end, text=s['text'], speaker=str(s.get('speaker',''))[:100], favorite=bool(s.get('favorite')))
        if 'asr_text' in s:
            row['asr_text'] = str(s['asr_text'])[:20000]
        for key in ('term_checks','term_corrections'):
            if s.get(key):
                if not isinstance(s[key], list) or len(s[key]) > 100:
                    raise ValueError('术语提示格式无效')
                row[key] = [{'heard':str(c['heard'])[:100], 'suggestion':str(c['suggestion'])[:100]} for c in s[key]]
        out.append(row)
    return out


def backup_before_upgrade(data):
    path = data/'library.sqlite3'
    if not path.exists():
        return
    db = sqlite3.connect(path, timeout=30)
    try:
        cols = [r[1] for r in db.execute('PRAGMA table_info(recordings)')]
        if cols and 'library_id' not in cols:
            folder = data/'backups'
            folder.mkdir(exist_ok=True)
            target = folder/'before-0.4.sqlite3'
            if not target.exists():
                other = sqlite3.connect(target)
                try:
                    db.backup(other)
                finally:
                    other.close()
    finally:
        db.close()


def initialize(db, canonicalize):
    cols = {r[1] for r in db.execute('PRAGMA table_info(recordings)')}
    for column, declaration in [('library_id', "TEXT NOT NULL DEFAULT 'default'"),
                                ('current_version', 'INTEGER NOT NULL DEFAULT 0'),
                                ('media_sha256', "TEXT NOT NULL DEFAULT ''")]:
        if column not in cols:
            db.execute(f'ALTER TABLE recordings ADD COLUMN {column} {declaration}')
    db.executescript('''
    CREATE TABLE IF NOT EXISTS libraries (id TEXT PRIMARY KEY, name TEXT NOT NULL, created REAL NOT NULL);
    CREATE TABLE IF NOT EXISTS library_folders (library_id TEXT NOT NULL,name TEXT NOT NULL,PRIMARY KEY(library_id,name));
    CREATE TABLE IF NOT EXISTS transcript_versions (
      recording_id TEXT NOT NULL, number INTEGER NOT NULL, created REAL NOT NULL,
      kind TEXT NOT NULL, segments TEXT NOT NULL, duration REAL NOT NULL, metadata TEXT NOT NULL,
      PRIMARY KEY(recording_id,number));
    CREATE TABLE IF NOT EXISTS transcription_runs (
      id TEXT PRIMARY KEY, recording_id TEXT NOT NULL, created REAL NOT NULL, finished REAL,
      status TEXT NOT NULL, base_version INTEGER NOT NULL, version_number INTEGER,
      config TEXT NOT NULL,error TEXT NOT NULL DEFAULT '');
    CREATE INDEX IF NOT EXISTS recordings_library ON recordings(library_id,created);
    ''')
    db.execute('INSERT OR IGNORE INTO libraries VALUES (?,?,?)',('default','我的录音库',time.time()))
    db.execute("INSERT OR IGNORE INTO library_folders SELECT 'default',name FROM folders")
    db.execute("UPDATE transcription_runs SET status='interrupted',finished=?,error='上次处理被中断' WHERE status IN ('queued','transcribing')",(time.time(),))
    for row in db.execute("SELECT * FROM recordings WHERE current_version=0 AND segments!='[]'").fetchall():
        original = raw_segments(json.loads(row['segments']))
        if not original:
            continue
        create_version(db,row['id'],original,'升级前原稿',{'legacy':True},duration=row['duration'],force=True)
        normalized = canonicalize(original)
        if normalized != original:
            create_version(db,row['id'],normalized,'兼容简体与已确认术语',{'from_version':1},force=True)


def active_library(db):
    pref = db.execute("SELECT value FROM preferences WHERE key='active_library'").fetchone()
    lid = pref[0] if pref else 'default'
    row = db.execute('SELECT * FROM libraries WHERE id=?',(lid,)).fetchone()
    return dict(row or db.execute("SELECT * FROM libraries WHERE id='default'").fetchone())


def libraries(db):
    return [dict(r) for r in db.execute('''SELECT l.*,
      (SELECT count(*) FROM recordings r WHERE r.library_id=l.id AND r.deleted=0) AS recordings,
      (SELECT count(*) FROM recordings r WHERE r.library_id=l.id AND r.status IN ('queued','transcribing')) AS tasks
      FROM libraries l ORDER BY l.created,l.id''')]


def create_library(db, name, imported=False):
    name = str(name).strip()[:80]
    if not name:
        raise ValueError('请输入库名称')
    names = {r[0].casefold() for r in db.execute('SELECT name FROM libraries')}
    if name.casefold() in names:
        if not imported:
            raise ValueError('已存在同名库，请换一个名称')
        base, n = name[:60], 1
        while name.casefold() in names:
            name = f'{base}（导入 {n}）'; n += 1
    lid = uuid.uuid4().hex
    db.execute('INSERT INTO libraries VALUES (?,?,?)',(lid,name,time.time()))
    return lid


def select_library(db, lid):
    if not db.execute('SELECT id FROM libraries WHERE id=?',(lid,)).fetchone():
        raise ValueError('录音库不存在')
    db.execute("INSERT OR REPLACE INTO preferences VALUES ('active_library',?)",(lid,))


def add_folder(db, lid, name):
    if name:
        db.execute('INSERT OR IGNORE INTO library_folders VALUES (?,?)',(lid,name))
        if lid == 'default':
            db.execute('INSERT OR IGNORE INTO folders VALUES (?)',(name,))


def create_version(db, rid, segments, kind, metadata=None, duration=None, expected=None, force=False):
    if not db.in_transaction:
        db.execute('BEGIN IMMEDIATE')
    row = db.execute('SELECT * FROM recordings WHERE id=?',(rid,)).fetchone()
    if row is None:
        raise ValueError('录音不存在')
    if expected is not None and int(expected) != row['current_version']:
        raise Conflict('最新版本已变化，草稿尚未覆盖，请先重新打开最新版本')
    segments = raw_segments(segments)
    if not force and json.loads(row['segments']) == segments:
        return row['current_version']
    number = row['current_version']+1
    value = json.dumps(segments,ensure_ascii=False)
    duration = row['duration'] if duration is None else duration
    db.execute('INSERT INTO transcript_versions VALUES (?,?,?,?,?,?,?)',
        (rid,number,time.time(),kind,value,duration,json.dumps(metadata or {},ensure_ascii=False)))
    db.execute("UPDATE recordings SET segments=?,current_version=?,duration=?,status='ready',error='' WHERE id=?",(value,number,duration,rid))
    return number


def versions(db, rid):
    row = db.execute('SELECT id,title,current_version,library_id FROM recordings WHERE id=?',(rid,)).fetchone()
    if not row:
        raise ValueError('录音不存在')
    snapshots = []
    for r in db.execute('SELECT number,created,kind,duration,metadata FROM transcript_versions WHERE recording_id=? ORDER BY number DESC',(rid,)):
        item = dict(r); item['metadata'] = json.loads(item['metadata']); snapshots.append(item)
    runs = []
    for r in db.execute('SELECT * FROM transcription_runs WHERE recording_id=? ORDER BY created DESC LIMIT 200',(rid,)):
        item=dict(r); item['config']=json.loads(item['config']); runs.append(item)
    return {'recording':dict(row),'versions':snapshots,'runs':runs,'current_version':row['current_version']}


def version(db, rid, number):
    row = db.execute('SELECT * FROM transcript_versions WHERE recording_id=? AND number=?',(rid,int(number))).fetchone()
    if not row:
        raise ValueError('历史版本不存在')
    item=dict(row);item['segments']=json.loads(item['segments']);item['metadata']=json.loads(item['metadata'])
    return item


def media_hash(db, row, media, persist=True):
    if row['media_sha256']:
        return row['media_sha256']
    h=hashlib.sha256()
    with (media/row['filename']).open('rb') as stream:
        for block in iter(lambda:stream.read(1048576),b''):
            h.update(block)
    digest=h.hexdigest()
    if persist:
        db.execute('UPDATE recordings SET media_sha256=? WHERE id=?',(digest,row['id']))
    return digest


def document(db, rid, number, media):
    row=db.execute('SELECT * FROM recordings WHERE id=?',(rid,)).fetchone()
    if not row:
        raise ValueError('录音不存在')
    snap=version(db,rid,number)
    return {'format':'soundshelf.transcript','format_version':1,
            'recording':{'id':rid,'title':row['title'],'library_id':row['library_id'],'media_sha256':media_hash(db,row,media)},
            'version':snap}


def open_document(db, doc, media):
    if not isinstance(doc,dict) or doc.get('format')!='soundshelf.transcript' or doc.get('format_version')!=1:
        raise ValueError('不是声迹转写文档，请选择 .soundtext 文件')
    identity=doc['recording'];snap=doc['version']
    segments=raw_segments(snap['segments'])
    number=int(snap['number'])
    created=float(snap['created'])
    duration=float(snap.get('duration',0))
    if not 1 <= number < 1e9 or not 0<=created<1e12 or not 0<=duration<1e8:
        raise ValueError('文档版本信息无效')
    digest=str(identity.get('media_sha256',''))
    if not re.fullmatch('[a-fA-F0-9]{64}',digest):
        raise ValueError('文档缺少有效原音标识')
    row=db.execute('SELECT * FROM recordings WHERE id=? AND deleted=0',(str(identity.get('id','')),)).fetchone()
    if row is not None and media_hash(db,row,media).lower()!=digest.lower():
        row=None
    if row is None:
        row=db.execute('SELECT * FROM recordings WHERE media_sha256=? AND deleted=0',(digest.lower(),)).fetchone()
    return {'id':row['id'] if row else None,'title':str(identity.get('title','转写文档'))[:200],
            'segments':segments,'current_version':number,'version_created':created,'version_kind':str(snap.get('kind','历史文档'))[:80],
            'duration':duration,'created':created,'folder':'外部转写文档','status':'ready','deleted':0,
            'audio_available':row is not None,'readonly':True}
