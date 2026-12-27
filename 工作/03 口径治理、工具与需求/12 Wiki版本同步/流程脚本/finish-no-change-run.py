"""Close a healthy pull with no source delta, without commits or notifications."""  # 关闭一个健康拉取，没有源变化，没有提交或通知。
from pathlib import Path  # 导入 pathlib 模块，用于处理文件路径。
import argparse, json, os, subprocess  # 导入 argparse、json、os、subprocess 模块，用于处理命令行参数、JSON 数据、文件系统、子进程。
import re  # 导入 re 模块，用于正则表达式匹配。
from repo_time import rome_iso  # 导入 repo_time 模块，用于获取 Rome 时间。

ROOT=Path(__file__).resolve().parent  # 获取当前脚本的根目录。
def read(p): return json.loads(p.read_text(encoding='utf-8-sig'))  # 读取 JSON 文件，返回解析后的 Python 对象。
def save(p,v):  # 保存 Python 对象到 JSON 文件。
    """Save a Python object to a JSON file."""  # 保存 Python 对象到 JSON 文件。
    tmp=p.with_suffix(p.suffix+'.next')  # 创建临时文件路径，用于写入 JSON 数据。
    tmp.write_text(json.dumps(v,ensure_ascii=False,indent=2)+'\n',encoding='utf-8')  # 写入 JSON 数据到临时文件。
    os.chmod(tmp,0o644)  # 设置临时文件权限为 644。
    os.replace(tmp,p)  # 替换临时文件为原始文件。 
if __name__=='__main__':  # 主程序入口。
    parser=argparse.ArgumentParser()  # 创建 argparse 解析器，用于解析命令行参数。
    parser.add_argument('--run-dir',type=Path,required=True)  # 添加必填参数 --run-dir，用于指定运行目录。
    parser.add_argument('--heartbeat-trigger')  # 添加可选参数 --heartbeat-trigger，用于指定是否是心跳触发的同步。
    args=parser.parse_args()  # 解析命令行参数。
    snapshot=read(args.run_dir/'pull-snapshot.json')  # 读取拉取快照 JSON 文件。
    state=read(ROOT/'state.json')  # 读取状态 JSON 文件。
    ledger=read(ROOT/'lark-delivery.json')  # 读取 Lark 交付 JSON 文件。
    rows=snapshot['repositories']  # 从拉取快照 JSON 文件中提取仓库列表。
       assert all(r['pullStatus'] in ('success','skipped_pinned_submodule') for r in rows)  # 检查所有仓库的拉取状态是否为成功或跳过固定子模块。
    assert not ledger.get('pending')  # 检查 Lark 交付 JSON 文件中是否有待处理的交付。
    assert all(v.get('status')=='sent' for v in ledger.get('deliveries',[]))  # 检查 Lark 交付 JSON 文件中所有交付的状态是否为已发送。
    business=[r for r in rows if r['wikiReviewRequired']]  # 从仓库列表中筛选出需要 Wiki 审核的仓库。
    scope=read(ROOT/'scope.json') if (ROOT/'scope.json').exists() else None  # 读取范围 JSON 文件，如果存在。
    if scope:  # 如果范围 JSON 文件存在。
        assert {r['path'] for r in business}==set(scope['wikiReviewPaths'])  # 检查所有需要 Wiki 审核的仓库路径是否在范围 JSON 文件中。
    assert all(r['reviewBase']==r['afterPull'] and not r['existingPending'] for r in business)  # 检查所有需要 Wiki 审核的仓库的审核基础是否与拉取后一致，且是否有待处理的交付。  
    for r in rows:
        path=ROOT.parent/r['path']  # 构建仓库路径。
        head=subprocess.check_output(['git','rev-parse','HEAD'],cwd=path,encoding='ascii').strip()  # 获取当前分支的 HEAD 提交哈希。
        assert head==r.get('afterPull',r['before']),r['path']  # 检查当前分支的 HEAD 提交哈希是否与拉取后一致。
        status=subprocess.check_output(['git','status','--porcelain'],cwd=path,encoding='utf-8',stderr=subprocess.DEVNULL)  # 获取当前分支的 Git 状态。
        assert not status.strip(),r['name']  # 检查当前分支的 Git 状态是否为空。
       now=rome_iso()  # 获取 Rome 时间。
    save(ROOT/'state.json',state)  # 保存状态 JSON 文件。
    for entry in state['repositories']:  # 遍历状态 JSON 文件中的仓库列表。
        if entry['syncWiki']:  # 如果仓库需要同步 Wiki。
            # 更新 Wiki 检查记录。  
            entry['lastWikiCheck']={'at':now,'fromSha':entry['lastWikiReviewedSha'],  # 更新 Wiki 检查记录。
              'toSha':entry['lastPulledSha'],'result':'no_new_commits','pendingCount':0}  # 更新 Wiki 检查记录。
    result={'runId':args.run_dir.name,'status':'complete_no_business_changes','timezone':'Europe/Rome',  # 构建结果 JSON 文件。
      'runType':'scheduled_sync' if args.heartbeat_trigger else 'manual_sync',  # 构建结果 JSON 文件。
      'startedAt':snapshot['startedAt'],'completedAt':now,  # 构建结果 JSON 文件。
      'repositories':rows,'pullSuccessCount':sum(r['pullStatus']=='success' for r in rows),'businessReviewCount':len(business),  # 构建结果 JSON 文件。
      'pinnedSubmoduleCount':sum(r['pullStatus']=='skipped_pinned_submodule' for r in rows),'newRepositories':0,  # 构建结果 JSON 文件。
      'wikiFiles':[],'wikiCommitSha':None,'wikiPush':'not_needed','businessChanges':[],  # 构建结果 JSON 文件。
      'offlineGates':'not_rerun_no_Wiki_changes','reportPublication':'not_required_no_new_wiki_push',  # 构建结果 JSON 文件。
      'larkDelivery':'not_sent_no_new_wiki_push','pending':[],  # 构建结果 JSON 文件。
      'verificationGaps':['No production, deployment, configuration, ODS/ETL or online business validation performed.',  # 构建结果 JSON 文件。
                          'Recorded times reflect the actual trigger/execution; this does not establish on-time execution at the scheduled 10:00.']}  # 构建结果 JSON 文件。
    if args.heartbeat_trigger:  # 如果是心跳触发的同步。
        result['heartbeatTriggeredAt']=rome_iso(args.heartbeat_trigger)  # 构建结果 JSON 文件。
    save(args.run_dir/'result.json',result)  # 保存结果 JSON 文件。
    save(args.run_dir/'business-changes.json',[])  # 保存业务变化 JSON 文件。
    lines=['# 本轮同步报告','',f'实际执行：{snapshot["startedAt"]} → {now}（Europe/Rome）。',
      (f'调度记录触发时间：{rome_iso(args.heartbeat_trigger)}；本记录不将实际执行时间冒充计划 10:00。'  # 构建报告。
       if args.heartbeat_trigger else '触发方式：用户要求立即手动执行，未改变隔周调度计划。'),'',
      f'共发现 {len(rows)} 个工作树，{result["pullSuccessCount"]}个独立仓库完成 git pull --ff-only --no-rebase；{result["pinnedSubmoduleCount"]}个嵌套子模块保持父仓库固定提交。无失败或待处理业务范围。','',
      '| 仓库 | 拉取前 SHA | 拉取后 SHA | Wiki 核对 |','| --- | --- | --- | --- |']
    for r in rows:
        scope=('已检查基线到当前 HEAD 相同，无新增提交' if r['wikiReviewRequired'] else
               '固定子模块，随父仓库版本' if r['pullStatus']=='skipped_pinned_submodule' else '只拉取，不作为业务变化来源')
        lines.append(f'| {r["path"]} | {r["before"]} | {r.get("afterPull",r["before"])} | {scope} |')
    lines+=['','## 处理结果','',
      f'- {len(business)}个配置维护仓库均与上次已核对提交完全一致，pending 为空，不重复扫描已消费历史范围、不重写 Wiki 或刷新页面日期。',
      '- jet-data-knowledge 自身提交不触发业务核对或递归报告。未修改、暂存、提交或推送任何仓库文件。',
      '- 全部仓库拉取后 HEAD 与快照一致，工作区保持干净。因 Wiki 无变化，未重复运行质量门禁或在线探针。',
      '- 先前报告发布及群投递均已完成、无 pending。本轮无新 Wiki push，不发布重复双报告，也不向 Lark 发送成功通知。',
      '- 所有源代码核对基线保持原值；仅保存本轮拉取与无变化检查进度。生产发布、配置、ODS/ETL 及业务结果未验证。']
    (args.run_dir/'report.md').write_text('\n'.join(lines)+'\n',encoding='utf-8')  # 写入报告到 Markdown 文件。
    state['lastRun']={'runId':args.run_dir.name,'runType':result['runType'],'status':result['status'],
      'startedAt':snapshot['startedAt'],'completedAt':now,'reportPath':'reports/'+args.run_dir.name,  
      'pullSuccessCount':result['pullSuccessCount'],'businessReviewCount':len(business),'wikiPush':'not_needed','deliveryStatus':'not_required_no_new_wiki_push'}
    if args.heartbeat_trigger:
        state['lastScheduledRun']=dict(state['lastRun'],heartbeatTriggeredAt=result['heartbeatTriggeredAt'])
    save(ROOT/'state.json',state)
    print(json.dumps({'status':result['status'],'pulled':result['pullSuccessCount'],'businessRepositories':len(business),'wikiChanges':0,'larkRequests':0,'pending':0}))
