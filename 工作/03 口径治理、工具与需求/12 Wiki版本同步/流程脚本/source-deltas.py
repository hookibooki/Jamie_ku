from pathlib import Path
import argparse,json,subprocess
ROOT=Path(__file__).resolve().parent
parser=argparse.ArgumentParser(); parser.add_argument('--run-dir',type=Path,required=True); args=parser.parse_args()
snapshot=json.loads((args.run_dir/'pull-snapshot.json').read_text(encoding='utf-8'))
out=[]
for row in snapshot['repositories']:
    if row.get('pullStatus')!='success': continue
    if not row['wikiReviewRequired'] or row['reviewBase']==row['afterPull']: continue
    cwd=ROOT.parent/row['path']
    def git(*parts): return subprocess.check_output(['git','-c','core.quotepath=false',*parts],cwd=cwd,encoding='utf-8').strip()
    initial=row['reviewBase'] is None
    interval=None if initial else row['reviewBase']+'..'+row['afterPull']
    if not initial:
        subprocess.run(['git','merge-base','--is-ancestor',row['reviewBase'],row['afterPull']],cwd=cwd,check=True)
    entry={'name':row['name'],'fromSha':row['reviewBase'],'toSha':row['afterPull'],
      'reviewMode':'initial_snapshot' if initial else 'incremental',
      'commits':git('log','-8','--format=%h %s',row['afterPull']).splitlines() if initial else git('log','--format=%h %s',interval).splitlines(),
      'files':git('ls-files').splitlines() if initial else git('diff','--name-only',interval).splitlines(),
      'headEvidence':git('log','-1','--format=%H %aI %s')}
    out.append(entry)
(args.run_dir/'source-deltas.json').write_text(json.dumps(out,ensure_ascii=False,indent=2),encoding='utf-8')
print(json.dumps(out,ensure_ascii=True))
