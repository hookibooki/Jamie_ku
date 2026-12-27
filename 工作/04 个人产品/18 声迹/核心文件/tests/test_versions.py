"""Exercise immutable history, library portability and candidate retrieval through HTTP."""
import copy
import io
import json
from pathlib import Path
import sqlite3
import tempfile
import unittest
import urllib.error
import zipfile
from unittest.mock import Mock, patch
import test_library as legacy
from contextlib import closing


class VersionIntegration(legacy.LibraryIntegration):
    # Avoid inheriting the legacy test cases, which run in their own class below.
    test_script_normalization_and_preferences = None
    test_complete_library_roundtrip = None
    test_untrusted_requests_and_invalid_timestamps = None

    def setUp(self):
        self.request('/api/libraries/create', {'name':self.id()})

    def add(self, text='受信和近身，jenny 检查枚举值。'):
        rid=self.request('/api/upload',b'RIFFtest-'+self.id().encode(),{'X-Filename':'history.wav'})['id']
        self.request('/api/update',{'id':rid,'segments':[dict(start=0,end=5,text=text)],'expected_version':0})
        return rid

    def snapshot(self,rid,n):
        return self.request(f'/api/version?record_id={rid}&number={n}')

    def test_append_only_history_conflict_and_restore(self):
        rid=self.add()
        original=self.snapshot(rid,1)
        changed=copy.deepcopy(original['segments']);changed[0]['text']='授信和禁申，jenny 检查枚举值。'
        self.request('/api/update',{'id':rid,'segments':changed,'expected_version':1})
        self.assertEqual(self.snapshot(rid,1),original)
        with self.assertRaises(urllib.error.HTTPError) as caught:
            self.request('/api/update',{'id':rid,'segments':[],'expected_version':1})
        self.assertEqual(caught.exception.code,409)
        self.assertEqual(self.request('/api/versions?record_id='+rid)['current_version'],2)
        result=self.request('/api/versions/restore',{'id':rid,'number':1,'expected_version':2})
        self.assertEqual(result['number'],3)
        self.assertEqual(self.snapshot(rid,1),original)
        self.assertEqual(self.snapshot(rid,3)['segments'],original['segments'])
        self.assertEqual(self.snapshot(rid,2)['segments'][0]['text'],changed[0]['text'])
        self.request('/api/update',{'id':rid,'segments':original['segments'],'expected_version':3})
        self.assertEqual(self.request('/api/versions?record_id='+rid)['current_version'],3)

    def test_file_scoped_phonetic_search_preserves_text(self):
        rid=self.add('今天收信，近身查看树窗，jenny 写了每句值。')
        second=self.add('授信、禁申、数仓、枚举值')
        before=self.snapshot(rid,1)
        for query in ('授信','禁申','数仓','枚举值'):
            result=self.request('/api/search',{'id':rid,'query':query,'near':True})
            self.assertEqual(result['total'],1,query)
            self.assertNotEqual(result['hits'][0]['kind'],'精确')
            self.assertEqual(self.request('/api/search',{'id':rid,'query':query,'near':False})['total'],0)
        self.assertEqual(self.request('/api/search',{'id':rid,'query':'JENNY','near':False})['hits'][0]['kind'],'精确')
        self.assertEqual(self.request('/api/search',{'id':second,'query':'数仓','near':False})['total'],1)
        self.assertEqual(self.snapshot(rid,1),before)
        updated=copy.deepcopy(before['segments']);updated[0]['text']='新的正文'
        self.request('/api/update',{'id':rid,'segments':updated,'expected_version':1})
        self.assertEqual(self.request('/api/search',{'id':rid,'query':'jenny'})['total'],0)
        self.assertEqual(self.request('/api/search',{'id':rid,'number':1,'query':'jenny'})['total'],1)

    def test_portable_library_all_versions_documents_and_move(self):
        rid=self.add()
        original=self.snapshot(rid,1)
        self.request('/api/update',{'id':rid,'segments':[dict(start=0,end=5,text='最新稿')],'expected_version':1})
        doc=self.request(f'/api/document?record_id={rid}&number=1')
        raw=self.request('/api/backup')
        with zipfile.ZipFile(io.BytesIO(raw)) as z:
            self.assertEqual(len([p for p in z.namelist() if p.endswith('.soundtext')]),2)
            self.assertEqual(len([p for p in z.namelist() if p.startswith('media/')]),1)
        result=self.request('/api/libraries/import',raw,{'Content-Type':'application/octet-stream'})
        records=self.request('/api/library')['recordings']
        self.assertEqual(len(records),1)
        imported=records[0]
        self.assertNotEqual(imported['id'],rid)
        self.assertEqual(imported['current_version'],2)
        self.assertEqual(self.snapshot(imported['id'],1)['segments'],original['segments'])
        # Remove the original audio identity from the catalogue: resolve the old doc via hash.
        self.request('/api/update',{'id':rid,'deleted':True})
        opened=self.request('/api/documents/open',{'document':doc})
        self.assertEqual(opened['id'],imported['id'])
        self.assertTrue(opened['audio_available'])
        self.assertEqual(opened['segments'],original['segments'])
        self.assertEqual(self.request('/api/library')['recordings'][0]['current_version'],2)
        empty=self.request('/api/libraries/create',{'name':'empty '+self.id()})['library_id']
        self.assertEqual(self.request('/api/library')['recordings'],[])
        self.request('/api/update',{'id':imported['id'],'library_id':empty,'folder':'项目 A'})
        self.assertEqual(self.request('/api/library')['recordings'][0]['current_version'],2)
        self.assertEqual(len(self.request('/api/versions?record_id='+imported['id'])['versions']),2)
        self.request('/api/update',{'id':imported['id'],'deleted':True})
        opened=self.request('/api/documents/open',{'document':doc})
        self.assertFalse(opened['audio_available'])
        self.assertEqual(opened['segments'],original['segments'])

    def test_invalid_archive_rolls_back_media_and_library(self):
        rid=self.add()
        raw=self.request('/api/backup')
        libraries=self.request('/api/libraries')
        media=set(self.server.MEDIA.iterdir())
        with zipfile.ZipFile(io.BytesIO(raw)) as source:
            entries={p:source.read(p) for p in source.namelist()}
        manifest=json.loads(entries['library.json'])
        manifest['recordings'][0]['runs']=[{'config':'not json'}]
        entries['library.json']=json.dumps(manifest).encode()
        bad=io.BytesIO()
        with zipfile.ZipFile(bad,'w') as z:
            for key,value in entries.items():z.writestr(key,value)
        with self.assertRaises(urllib.error.HTTPError) as caught:
            self.request('/api/libraries/import',bad.getvalue(),{'Content-Type':'application/octet-stream'})
        self.assertEqual(caught.exception.code,400)
        self.assertEqual(set(self.server.MEDIA.iterdir()),media)
        self.assertEqual(self.request('/api/libraries'),libraries)
        doc=self.request(f'/api/document?record_id={rid}&number=1')
        doc['version']['duration']=float('nan')
        with self.assertRaises(urllib.error.HTTPError) as caught:
            self.request('/api/documents/open',{'document':doc})
        self.assertEqual(caught.exception.code,400)

    def test_v1_backup_compatibility(self):
        raw=io.BytesIO()
        with zipfile.ZipFile(raw,'w') as z:
            z.writestr('media/old.wav',b'old audio')
            z.writestr('library.json',json.dumps({'version':1,'folders':['旧文件夹'],
                'recordings':[{'filename':'old.wav','title':'旧版备份','folder':'旧文件夹',
                'segments':json.dumps([dict(start=0,end=1,text='這是旧稿')])}]}))
        self.request('/api/libraries/import',raw.getvalue(),{'Content-Type':'application/octet-stream'})
        item=self.request('/api/library')['recordings'][0]
        self.assertEqual(item['current_version'],1)
        self.assertEqual(item['segments'][0]['text'],'這是旧稿')
        self.assertIn('旧文件夹',self.request('/api/library')['folders'])

    def test_failed_retranscription_preserves_last_good_version(self):
        rid=self.add()
        original=self.snapshot(rid,1)
        failed_model=Mock(hf_tokenizer=None)
        failed_model.transcribe.side_effect=ValueError('模拟解码失败')
        with patch.object(self.server,'cached_models',return_value={'small':'test-model'}), patch.object(self.server,'MODELS',{'small':failed_model}), patch.object(self.server,'JOBS') as jobs:
            self.request('/api/transcribe',{'id':rid,'model':'small','expected_version':1})
            jobs.get.side_effect=[jobs.put.call_args.args[0],SystemExit]
            with self.assertRaises(SystemExit):self.server.worker()
        info=self.request('/api/versions?record_id='+rid)
        self.assertEqual(info['current_version'],1)
        self.assertEqual(info['runs'][0]['status'],'error')
        self.assertEqual(self.snapshot(rid,1),original)
        item=next(r for r in self.request('/api/library')['recordings'] if r['id']==rid)
        self.assertEqual(item['segments'],original['segments'])
        self.assertEqual(item['status'],'error')


class Migration(unittest.TestCase):
    def test_upgrade_backup_original_and_idempotence(self):
        import server
        data,media=server.DATA,server.MEDIA
        try:
            with tempfile.TemporaryDirectory() as folder:
                server.DATA=Path(folder);server.MEDIA=server.DATA/'media'
                path=server.DATA/'library.sqlite3'
                old=[dict(start=0,end=2,text='這個树仓由 jenny 使用。',favorite=True,speaker='陳老師')]
                with closing(sqlite3.connect(path)) as db:
                    db.executescript('''CREATE TABLE recordings(id TEXT PRIMARY KEY,title TEXT NOT NULL,filename TEXT NOT NULL,folder TEXT NOT NULL DEFAULT '',created REAL NOT NULL,size INTEGER NOT NULL,duration REAL NOT NULL DEFAULT 0,status TEXT NOT NULL DEFAULT 'pending',error TEXT NOT NULL DEFAULT '',segments TEXT NOT NULL DEFAULT '[]',deleted INTEGER NOT NULL DEFAULT 0); CREATE TABLE folders(name TEXT PRIMARY KEY); CREATE TABLE preferences(key TEXT PRIMARY KEY,value TEXT NOT NULL);''')
                    db.execute('INSERT INTO recordings (id,title,filename,created,size,duration,status,segments) VALUES (?,?,?,?,?,?,?,?)',('old','历史录音','old.wav',100,3,2,'ready',json.dumps(old)))
                    db.execute("INSERT INTO folders VALUES ('旧项目')")
                    db.commit()
                server.initialize();server.initialize()
                with server.connect() as db:
                    import storage
                    versions=storage.versions(db,'old')
                    self.assertEqual(len(versions['versions']),2)
                    self.assertEqual(storage.version(db,'old',1)['segments'][0]['text'],old[0]['text'])
                    self.assertEqual(storage.version(db,'old',2)['segments'][0]['text'],'这个数仓由 jenny 使用。')
                    self.assertEqual(db.execute('SELECT library_id FROM recordings').fetchone()[0],'default')
                backup=server.DATA/'backups/before-0.4.sqlite3'
                with closing(sqlite3.connect(backup)) as db:
                    self.assertEqual(json.loads(db.execute('SELECT segments FROM recordings').fetchone()[0]),old)
                    self.assertNotIn('current_version',[r[1] for r in db.execute('PRAGMA table_info(recordings)')])
        finally:
            server.DATA,server.MEDIA=data,media


if __name__=='__main__':unittest.main()
