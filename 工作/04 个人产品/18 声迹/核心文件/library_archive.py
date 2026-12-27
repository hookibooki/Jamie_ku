"""Portable library ZIP: media, every immutable version and readable transcript files."""
import hashlib
import json
import math
from pathlib import Path
import shutil
import tempfile
import time
import uuid
import zipfile
import storage

MAX_BYTES=2*1024**3


def stamp(seconds):
    ms=max(0,round(seconds*1000))
    return f'{ms//3600000:02}:{ms//60000%60:02}:{ms//1000%60:02},{ms%1000:03}'


def srt(segments):
    return '\n\n'.join(f"{i+1}\n{stamp(s['start'])} --> {stamp(s['end'])}\n{s.get('speaker','')+': ' if s.get('speaker') else ''}{s['text']}" for i,s in enumerate(segments))+'\n'


def export(db, media, lid, temp_dir):
    # Freeze one consistent catalogue view while background transcription can finish.
    if not db.in_transaction:db.execute('BEGIN')
    lib=db.execute('SELECT * FROM libraries WHERE id=?',(lid,)).fetchone()
    if lib is None:
        raise ValueError('录音库不存在')
    temp_dir.mkdir(exist_ok=True)
    handle=tempfile.NamedTemporaryFile(suffix='.zip',dir=temp_dir,delete=False);path=Path(handle.name);handle.close()
    try:
        items=[]
        rows=db.execute('SELECT * FROM recordings WHERE library_id=? ORDER BY created',(lid,)).fetchall()
        with zipfile.ZipFile(path,'w',zipfile.ZIP_DEFLATED,compresslevel=1) as archive:
            written=set()
            for index,row in enumerate(rows):
                item=dict(row)
                filename=item['filename']
                if Path(filename).name!=filename:
                    raise ValueError('本地媒体路径无效')
                item['media_sha256']=storage.media_hash(db,row,media,persist=False)
                item['versions']=[]
                for snaprow in db.execute('SELECT * FROM transcript_versions WHERE recording_id=? ORDER BY number',(item['id'],)):
                    snap=dict(snaprow);snap['segments']=json.loads(snap['segments']);snap['metadata']=json.loads(snap['metadata'])
                    item['versions'].append(snap)
                    doc={'format':'soundshelf.transcript','format_version':1,
                        'recording':{'id':item['id'],'title':item['title'],'library_id':lid,'media_sha256':item['media_sha256']},'version':snap}
                    base=f'transcripts/recording-{index+1}/v{snap["number"]:04}'
                    archive.writestr(base+'.soundtext',json.dumps(doc,ensure_ascii=False))
                    archive.writestr(base+'.srt',srt(snap['segments']))
                item['runs']=[dict(r) for r in db.execute('SELECT * FROM transcription_runs WHERE recording_id=? ORDER BY created',(item['id'],))]
                items.append(item)
                if filename not in written:
                    archive.write(media/filename,'media/'+filename);written.add(filename)
            folders=[r[0] for r in db.execute('SELECT name FROM library_folders WHERE library_id=?',(lid,))]
            archive.writestr('library.json',json.dumps({'version':2,'library':dict(lib),'recordings':items,'folders':folders},ensure_ascii=False))
        return path
    except Exception:
        path.unlink(missing_ok=True)
        raise


def restore(db, media, archive_file, extensions, new_library=False):
    written=[]
    try:
        with zipfile.ZipFile(archive_file) as archive:
            infos=archive.infolist()
            if len(infos)>100000 or len({i.filename for i in infos})!=len(infos):
                raise ValueError('备份文件条目无效或重复')
            if sum(i.file_size for i in infos)>MAX_BYTES:
                raise ValueError('库解压后超过 2 GB，请分库导出')
            info=archive.getinfo('library.json')
            if info.file_size>64*1024**2:
                raise ValueError('库索引超过 64 MB')
            manifest=json.loads(archive.read(info))
            if not isinstance(manifest,dict):raise ValueError('库索引格式无效')
            fmt=manifest.get('version')
            if fmt not in (1,2) or not isinstance(manifest.get('recordings'),list) or len(manifest['recordings'])>10000:
                raise ValueError('不是支持的录音库或旧版备份')
            db.execute('BEGIN IMMEDIATE')
            lid=storage.create_library(db,manifest.get('library',{}).get('name','导入的录音库'),imported=True) if new_library else storage.active_library(db)['id']
            for source in manifest['recordings']:
                oldfile=source['filename']
                if Path(oldfile).name!=oldfile or Path(oldfile).suffix.lower() not in extensions:
                    raise ValueError('库中的媒体路径无效')
                rid=uuid.uuid4().hex;filename=rid+Path(oldfile).suffix.lower();target=media/filename
                written.append(target)
                h=hashlib.sha256()
                with archive.open('media/'+oldfile) as stream,target.open('wb') as output:
                    while True:
                        block=stream.read(1048576)
                        if not block:break
                        output.write(block);h.update(block)
                digest=h.hexdigest()
                if source.get('media_sha256') and source['media_sha256']!=digest:
                    raise ValueError('录音文件校验失败，库可能不完整')
                created=float(source.get('created',time.time()));duration=float(source.get('duration',0))
                if not 0<=created<1e12 or not 0<=duration<1e8:
                    raise ValueError('录音时间信息无效')
                folder=str(source.get('folder',''))[:200]
                db.execute('INSERT INTO recordings (id,title,filename,folder,created,size,duration,status,deleted,library_id,media_sha256) VALUES (?,?,?,?,?,?,?,?,?,?,?)',
                    (rid,str(source.get('title','导入录音'))[:200],filename,folder,created,target.stat().st_size,duration,'pending',int(bool(source.get('deleted'))),lid,digest))
                snaps=source.get('versions',[]) if fmt==2 else []
                if not isinstance(snaps,list) or len(snaps)>10000:
                    raise ValueError('历史版本数量无效')
                if snaps:
                    if [s['number'] for s in snaps]!=list(range(1,len(snaps)+1)):
                        raise ValueError('库的版本号不连续或重复')
                    for snap in snaps:
                        seg=storage.raw_segments(snap['segments']);when=float(snap['created']);dur=float(snap.get('duration',duration))
                        if not 0<=when<1e12 or not 0<=dur<1e8:
                            raise ValueError('版本时间信息无效')
                        meta=snap.get('metadata',{})
                        if not isinstance(meta,dict) or len(json.dumps(meta))>65536:
                            raise ValueError('版本说明过大或无效')
                        db.execute('INSERT INTO transcript_versions VALUES (?,?,?,?,?,?,?)',
                            (rid,snap['number'],when,str(snap.get('kind','导入版本'))[:80],json.dumps(seg,ensure_ascii=False),dur,json.dumps(meta,ensure_ascii=False)))
                    latest=snaps[-1]
                    db.execute("UPDATE recordings SET segments=?,current_version=?,duration=?,status='ready' WHERE id=?",
                        (json.dumps(storage.raw_segments(latest['segments']),ensure_ascii=False),latest['number'],float(latest.get('duration',duration)),rid))
                else:
                    seg=storage.raw_segments(json.loads(source.get('segments','[]')))
                    if seg:
                        storage.create_version(db,rid,seg,'库导入',{'legacy_import':fmt==1},force=True)
                runs=source.get('runs',[])
                if not isinstance(runs,list) or len(runs)>10000:raise ValueError('处理记录数量无效')
                for run in runs:
                    status=run.get('status','interrupted')
                    if status not in ('queued','transcribing','ready','error','interrupted'):raise ValueError('处理状态无效')
                    if status in ('queued','transcribing'):status='interrupted'
                    config=run.get('config','{}')
                    config=json.loads(config) if isinstance(config,str) else config
                    if not isinstance(config,dict) or len(json.dumps(config))>65536:raise ValueError('处理配置无效')
                    when=float(run.get('created',time.time()));finished=run.get('finished')
                    finished=float(finished) if finished is not None else None
                    base=int(run.get('base_version',0));number=run.get('version_number')
                    number=int(number) if number is not None else None
                    if not 0<=when<1e12 or finished is not None and not 0<=finished<1e12 or not 0<=base<=len(snaps) or number is not None and not 1<=number<=len(snaps):
                        raise ValueError('处理记录版本或时间无效')
                    db.execute('INSERT INTO transcription_runs VALUES (?,?,?,?,?,?,?,?,?)',
                        (uuid.uuid4().hex,rid,when,finished,status,base,number,json.dumps(config,ensure_ascii=False),str(run.get('error',''))[:1000]))
                storage.add_folder(db,lid,folder)
            for name in manifest.get('folders',[]):
                storage.add_folder(db,lid,str(name)[:200])
            if new_library:storage.select_library(db,lid)
            db.commit()
            return {'ok':True,'library_id':lid,'count':len(manifest['recordings'])}
    except Exception:
        db.rollback()
        for path in written:path.unlink(missing_ok=True)
        raise
