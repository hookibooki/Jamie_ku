"""Test the built EXE directly in an isolated folder, without invoking Python for the app."""
import argparse
import base64
import hashlib
import io
import json
import os
from pathlib import Path
import re
import shutil
import sqlite3
import subprocess
import tempfile
import time
import urllib.error
import urllib.request

ROOT=Path(__file__).resolve().parent.parent

def main():
    p=argparse.ArgumentParser();p.add_argument('exe');p.add_argument('--output',default='docs/exe-verification.json');p.add_argument('--copy-alone',action='store_true');a=p.parse_args()
    source=Path(a.exe).resolve();checks=[]
    with tempfile.TemporaryDirectory(prefix='yun-exe-') as temp:
        folder=Path(temp);exe=source
        if a.copy_alone:
            exe=folder/'芸窗.exe';shutil.copyfile(source,exe)
        ready=folder/'ready.json';data=folder/'data';stop=folder/'stop'
        env=dict(os.environ);env.pop('PYTHONPATH',None);env.pop('PYTHONHOME',None);env['PATH']=str(Path(os.environ['SystemRoot'])/'System32')
        env['TAVILY_API_KEY']='';env['YUNCHUANG_LLM_KEY']=''
        data_args=[] if a.copy_alone else ['--data',str(data)]
        process=subprocess.Popen([str(exe),'--headless','--port','0',*data_args,'--ready-file',str(ready),'--stop-file',str(stop),'--run-seconds','120'],cwd=folder,env=env,creationflags=getattr(subprocess,'CREATE_NO_WINDOW',0))
        try:
            deadline=time.monotonic()+60
            while not ready.exists():
                if process.poll() is not None:raise RuntimeError('EXE exited before ready: '+str(process.returncode))
                if time.monotonic()>deadline:raise RuntimeError('EXE startup timed out')
                time.sleep(.1)
            runtime=json.loads(ready.read_text(encoding='utf-8'));url=runtime['url'];checks.append({'check':'frozen_runtime','ok':runtime['frozen']})
            checks.append({'check':'persistent_data_location','ok':Path(runtime['data_root'])==data})
            duplicate=subprocess.run([str(exe),'--headless','--port','0',*data_args,'--run-seconds','1'],cwd=folder,env=env,creationflags=getattr(subprocess,'CREATE_NO_WINDOW',0),timeout=30)
            checks.append({'check':'same_library_single_instance','ok':duplicate.returncode==2})
            def get(path):
                with urllib.request.urlopen(url+path,timeout=10) as r:return r.read()
            html=get('/').decode();token=re.search(r'name="yun-token" content="([^"]+)"',html).group(1)
            def post(path,obj):
                request=urllib.request.Request(url+path,data=json.dumps(obj).encode(),headers={'Content-Type':'application/json','X-Yun-Token':token})
                with urllib.request.urlopen(request,timeout=10) as r:return json.load(r)['result']
            for path in ('/','/app.js','/intelligence.js','/style.css','/intelligence.css','/api/state','/api/intel/state','/api/intel/openapi'):
                checks.append({'check':path,'ok':len(get(path))>10})
            pid=post('/api/paper/save',{'title':'EXE isolated fixture','authors':'Fixture','year':'2026','journal':'Test','author_status':'已确认'})
            fid=post('/api/attach',{'id':pid,'name':'fixture.pdf','data':base64.b64encode(b'%PDF-1.4\nfixture\n%%EOF').decode()})
            checks.append({'check':'sqlite_file_archive','ok':get('/api/file/'+fid).startswith(b'%PDF')})
            checks.append({'check':'xlsx_export','ok':get('/api/export?format=xlsx').startswith(b'PK')})
            bid=post('/api/intel/briefs/generate',{'date':'2000-01-01'})
            for _ in range(50):
                job=json.loads(get('/api/intel/jobs/'+bid))
                if job['status'] in ('已完成','失败'):break
                time.sleep(.1)
            if job['status']!='已完成':raise RuntimeError('Bundled brief generation failed: '+str(job))
            brief_id=job['result']['brief_id']
            checks.append({'check':'pdf_export','ok':get('/api/intel/briefs/'+brief_id+'/export?format=pdf').startswith(b'%PDF')})
            checks.append({'check':'docx_export','ok':get('/api/intel/briefs/'+brief_id+'/export?format=docx').startswith(b'PK')})
            checks.append({'check':'migration_persisted','ok':(data/'library.sqlite3').is_file()})
            stop.write_text('stop');process.wait(timeout=20)
            checks.append({'check':'clean_exit','ok':process.returncode==0})
        finally:
            if process.poll() is None:process.terminate();process.wait(timeout=10)
        gui_ready=folder/'gui-ready.json'
        gui_process=subprocess.Popen([str(exe),'--port','0',*data_args,'--ready-file',str(gui_ready),'--no-browser','--run-seconds','2'],cwd=folder,env=env,creationflags=getattr(subprocess,'CREATE_NO_WINDOW',0))
        try:
            gui_process.wait(timeout=60)
            checks.append({'check':'native_gui_start_and_exit','ok':gui_process.returncode==0 and gui_ready.exists()})
            checks.append({'check':'persistent_restart','ok':json.loads(gui_ready.read_text(encoding='utf-8'))['data_root']==str(data)})
            connection=sqlite3.connect('file:'+str(data/'library.sqlite3')+'?mode=ro',uri=True)
            try:checks.append({'check':'saved_records_survive_restart','ok':connection.execute('SELECT count(*) FROM papers').fetchone()[0]==1})
            finally:connection.close()
        finally:
            if gui_process.poll() is None:gui_process.terminate();gui_process.wait(timeout=10)
    result={'exe':str(source),'size':source.stat().st_size,'sha256':hashlib.sha256(source.read_bytes()).hexdigest(),'copied_alone':a.copy_alone,'python_removed_from_path':True,'checks':checks,'ok':all(c['ok'] for c in checks)}
    output=ROOT/a.output;output.parent.mkdir(parents=True,exist_ok=True);output.write_text(json.dumps(result,ensure_ascii=False,indent=2),encoding='utf-8')
    print(json.dumps(result,ensure_ascii=True),flush=True)
    if not result['ok']:raise SystemExit(1)

if __name__=='__main__':main()
