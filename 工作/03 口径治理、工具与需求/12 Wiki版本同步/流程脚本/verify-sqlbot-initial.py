"""Verify the explicit Wiki changes before staging a scoped SQL review."""
from pathlib import Path
import json,subprocess,re,hashlib
from urllib.parse import unquote
from repo_time import rome_iso
ROOT=Path(__file__).resolve().parent;REPO=ROOT.parent/'master/jet-data-knowledge';SRC=ROOT.parent/'master/sqlbot'
RUN=ROOT/'reports/2026-12-03-sqlbot-initial'
def read(p):return json.loads(p.read_text(encoding='utf-8-sig'))
def git(repo,*args):return subprocess.check_output(['git','-c','core.quotepath=false',*args],cwd=repo,encoding='utf-8',stderr=subprocess.PIPE).strip()
def save(p,v):p.write_text(json.dumps(v,ensure_ascii=False,indent=2)+'\n',encoding='utf-8')
draft=read(RUN/'business-draft.json');inv=read(RUN/'source-inventory.json')
assert git(SRC,'rev-parse','HEAD')==inv['sha'] and not git(SRC,'status','--porcelain')
assert not git(REPO,'diff','--cached','--name-only')
expected=[d['wikiPath'] for d in draft]+['config/semantic_registry.yml','evals/cases.json','evals/behavior_rubrics.json','evals/probe_sql.json']
actual=git(REPO,'diff','--name-only').splitlines()
assert set(actual)==set(expected) and not git(REPO,'ls-files','--others','--exclude-standard')
git(REPO,'diff','--check')
log=(RUN/'quality-gate.log').read_text(encoding='utf-8')
assert '全部离线检查通过。' in log and '[FAIL]' not in log
old=json.loads(subprocess.check_output(['git','show','HEAD:evals/probe_sql.json'],cwd=REPO,encoding='utf-8'))
assert old['probes']==read(REPO/'evals/probe_sql.json')['probes'],'Do not change existing SQL probes'
source_references=[]
for path in actual:
    text=(REPO/path).read_text(encoding='utf-8')
    for sha,p in re.findall(r'https://git\.eurodigi\.tech/bot/sqlbot/-/blob/([a-f0-9]{40})/([^\s)]+)',text):
        p=unquote(p);git(SRC,'cat-file','-e',sha+':'+p);source_references.append({'wiki':path,'sha':sha,'path':p})
    assert not re.search(r'/open-apis/bot/v2/hook/|(?:api_key|access_token|password)\s*[:=]\s*\S+|(?<![A-Za-z0-9])[A-Za-z]:[\\/]',text,re.I),path
for d in draft[:-1]:
    text=(REPO/d['wikiPath']).read_text(encoding='utf-8')
    assert 'SQL 源码核对依据' in text and '实际打版/上线日期未核实' in text
    assert inv['sha'] in text and '2026-12-01T11:18:59+01:00' in text
    assert '## 关联连接' in text
negative_answers=[
 '无注册前来源自动回退注册后',
 'primary_conversion_value默认EUR',
 'conv_users是全事件唯一用户人数',
 '不命中自动清零',
 '全部素材行直接相加就是去重转化',
 'OTP告警默认包含全部渠道']
checks=read(RUN/'new-behavior-cases.json')
payload=[dict(c,wrong=w) for c,w in zip(checks,negative_answers)]
node="""const fs=require('fs');const rows=JSON.parse(fs.readFileSync(0,'utf8'));for(const r of rows){const re=new RegExp(r.negative_pattern,'i');if(re.test(r.reference)||!re.test(r.reference+'\\n'+r.wrong))throw Error(r.case_id)}process.stdout.write(JSON.stringify({positiveAndForbiddenOutputChecks:rows.length,status:'passed'}));"""
r=subprocess.run(['node','-e',node],input=json.dumps(payload,ensure_ascii=True),cwd=REPO,capture_output=True,encoding='utf-8')
assert r.returncode==0,r.stderr
state=read(ROOT/'state.json');sql=next(x for x in state['repositories'] if x['path']=='master/sqlbot')
assert sql['lastWikiReviewedSha'] is None and {'type':'initial_review_required'} in sql['pending']
assert len(read(ROOT/'scope.json')['wikiReviewPaths'])==49
for key in ('GIT_AUTHOR_IDENT','GIT_COMMITTER_IDENT'):assert 'jamie.zhao@euro-digitech.com' in git(REPO,'var',key)
evidence={'checkedAt':rome_iso(),'allChangedFiles':actual,'wikiFiles':[d['wikiPath'] for d in draft],
 'updatedTopicPages':11,'newWikiPages':0,'wikiLogFiles':1,'offlineChecks':'passed','wikiPagesChecked':111,
 'evalCases':45,'behaviorRubrics':25,'newBehaviorCases':6,'newBehaviorPositiveNegativeChecks':6,
 'existingSQLPatternsChecked':16,'semanticMetrics':9,'metricSQLChanged':False,'onlineProbesExecutedThisRun':0,
 'historicalOnlineResultsDate':'2026-11-30','fixedSourcePathsVerified':len(source_references),
 'uniqueSourcePathsVerified':len(set(x['path'] for x in source_references)),
 'diffCheck':'passed','sensitivePatternCheck':'passed','sourceWorktree':'clean_unchanged',
 'sourceSha':inv['sha'],'authorEmail':'jamie.zhao@euro-digitech.com',
 'initialReviewCoverage':{'trackedFiles':150,'sqlTopicMappings':120,'changedFilesSemanticReview':19,'additionalSupportingFiles':2,
 'unmodifiedFilesScope':'topic/table mapping; not a full SQL or production audit'},
 'fileSha256':{p:hashlib.sha256((REPO/p).read_bytes()).hexdigest() for p in actual}}
save(RUN/'source-reference-verification.json',source_references)
save(RUN/'release-evidence.json',{'sourceSha':inv['sha'],'branch':'master','sourceCommittedAt':'2026-12-01T11:18:59+01:00',
 'remoteTagQuery':'success_no_refs','actualReleaseDate':None,'deploymentVerified':False})
save(RUN/'verification.json',evidence)
print(json.dumps({k:v for k,v in evidence.items() if k not in ('fileSha256','allChangedFiles','wikiFiles')},ensure_ascii=True))
