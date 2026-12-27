"""Publish two reviewed reports into the existing private knowledge repository."""
import argparse
import hashlib
import json
import re
import subprocess
from pathlib import Path
from urllib.parse import quote
import importlib.util
import os

ROOT = Path(__file__).resolve().parent
REPO = ROOT.parent / 'master/jet-data-knowledge'

def read(path):
    return json.loads(path.read_text(encoding='utf-8-sig'))

def save(path, value):
    temp = path.with_suffix(path.suffix + '.next')
    temp.write_text(json.dumps(value, ensure_ascii=False, indent=2)+'\n', encoding='utf-8')
    os.replace(temp, path)

def git(*args):
    return subprocess.check_output(['git', '-c', 'core.quotepath=false', *args],
                                   cwd=REPO, encoding='utf-8').strip()

def publish(run_dir, execute=False):
    result = read(run_dir / 'result.json')
    wiki = result['wikiCommitSha']
    if not re.fullmatch(r'[a-f0-9]{40}', wiki) or result.get('remoteVerifiedSha') != wiki:
        raise ValueError('Wiki push must be verified before report publication')
    slug = result['runId']
    if not re.fullmatch(r'[A-Za-z0-9_-]+', slug):
        raise ValueError('Run ID must be a safe directory name')
    module_spec = importlib.util.spec_from_file_location('renderer', ROOT / 'render-report.py')
    renderer = importlib.util.module_from_spec(module_spec)
    module_spec.loader.exec_module(renderer)
    renderer.render(run_dir, run_dir / 'rendered')
    prefix = 'docs/raw/04-reports/wiki-sync/' + slug
    files = [prefix+'/'+kind+'.md' for kind in ('technical', 'business')]
    contents = [(run_dir/'rendered'/Path(name).name).read_bytes().replace(b'\r\n', b'\n') for name in files]
    for body in contents:
        if re.search(rb'/open-apis/bot/v2/hook/|(?:api_key|access_token|password)\s*[:=]\s*\S+|(?<![A-Za-z0-9])[A-Za-z]:[\\/]', body, re.I):
            raise ValueError('Report contains a potential secret or local filesystem link')
    if not execute:
        return {'status':'prepared', 'files':files, 'networkRequests':0}
    if git('branch', '--show-current') != 'master':
        raise ValueError('Keep the existing knowledge master branch')
    subprocess.run(['git','merge-base','--is-ancestor',wiki,'HEAD'], cwd=REPO, check=True)
    manifest_path = run_dir / 'published-links.json'
    previous = read(manifest_path) if manifest_path.exists() else None
    if previous:
        report_sha = previous['reportCommitSha']
        if git('rev-parse','HEAD') != report_sha or git('status','--porcelain'):
            raise ValueError('Publication recovery requires the recorded clean report commit')
    else:
        if git('status', '--porcelain') or git('rev-list','--count','@{upstream}..HEAD') != '0':
            raise ValueError('Report publication requires a clean repository with no unpushed commits')
        for name, body in zip(files, contents):
            target = REPO / name
            if target.exists():
                raise ValueError('Report already exists without a publication manifest')
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(body)
        git('add', '--', *files)
        git('diff','--cached','--check')
        staged = git('diff','--cached','--name-only').splitlines()
        if sorted(staged) != sorted(files):
            raise ValueError('Only the two report files may be staged')
        git('commit','-m','DOCS: 发布本轮Wiki技术与业务查验报告')
        report_sha = git('rev-parse','HEAD')
        save(manifest_path, {'wikiCommitSha':wiki,'reportCommitSha':report_sha,'status':'committed_pending_push'})
    git('push','origin','master')
    remote = git('ls-remote','origin','refs/heads/master').split()[0]
    if remote != report_sha:
        raise ValueError('Remote report revision differs; inspect remote history before sending')
    for name, expected in zip(files, contents):
        actual = subprocess.check_output(['git','show',report_sha+':'+name],cwd=REPO)
        if actual != expected:
            raise ValueError('Committed report content differs from generated report')
    manifest = {'wikiCommitSha':wiki,'reportCommitSha':report_sha,'remoteVerifiedSha':remote,
                'status':'verified_pushed','reportFilesSha256':dict(zip(files,[hashlib.sha256(b).hexdigest() for b in contents]))}
    for kind, name in zip(('technical','business'), files):
        manifest[kind] = 'https://git.eurodigi.tech/ai/jet-data-knowledge/-/blob/'+report_sha+'/'+quote(name,safe='/')
    save(manifest_path, manifest)
    return manifest

if __name__ == '__main__':
    parser=argparse.ArgumentParser()
    parser.add_argument('--run-dir',type=Path,required=True)
    parser.add_argument('--publish',action='store_true')
    args=parser.parse_args()
    print(json.dumps(publish(args.run_dir,args.publish),ensure_ascii=True))
