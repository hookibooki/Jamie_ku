"""Discover and fast-forward clean clones; preserve separate Wiki review progress."""  # 发现并快速前向克隆干净的克隆；保留单独的 Wiki 审核进度。
from pathlib import Path  # 导入 Path 类，用于处理文件路径。
from concurrent.futures import ThreadPoolExecutor  # 导入 ThreadPoolExecutor 类，用于并行执行任务。
import argparse, json, os, re, subprocess  # 导入 argparse、json、os、re、subprocess 模块，用于命令行参数解析、JSON 处理、文件操作、正则表达式匹配、子进程执行。
from repo_time import rome_iso  # 导入 rome_iso 函数，用于将 ISO 时间字符串转换为时间戳。

# 定义根目录和工作空间  
ROOT=Path(__file__).resolve().parent  # 根目录，即当前脚本所在目录的父目录。
WORKSPACE=ROOT.parent  # 工作空间，即根目录的父目录。
BUSINESS={'jet-lbl','jet-lps','jet-mas','jet-mos','jet-ucs','jet-ags','jet-apv','jet-dmp','jet-ims'}  # 业务项目列表。
SCOPE_PATH=ROOT/'scope.json'  # scope.json 文件路径。
REVIEW_PATHS=set(json.loads(SCOPE_PATH.read_text(encoding='utf-8'))['wikiReviewPaths']) if SCOPE_PATH.exists() else None  # 审核路径集合。
SKIP={'.git','node_modules','target','build','dist','.venv','venv','__pycache__','repo-sync','.secrets'}  # 跳过目录集合。
def save(path,data):  # 保存 JSON 数据到文件。
    tmp=path.with_suffix(path.suffix+'.next')  # 临时文件路径，用于写入 JSON 数据。
    tmp.parent.mkdir(parents=True,exist_ok=True)  # 创建父目录，如果不存在。
    tmp.write_text(json.dumps(data,ensure_ascii=False,indent=2)+'\n',encoding='utf-8')  # 写入 JSON 数据到临时文件。
    os.chmod(tmp,0o644)  # 设置临时文件权限为 644。
    os.chown(tmp,os.getuid(),os.getgid())  # 设置临时文件所有者为当前用户和组。
    os.replace(tmp,path)  # 替换临时文件为最终文件。
def git(path,*args):  # 执行 Git 命令，返回结果。
    env=dict(os.environ,GIT_TERMINAL_PROMPT='0')  # 禁用 Git 终端提示。
    return subprocess.run(['git','-c','core.quotepath=false',*args],cwd=path,env=env,capture_output=True,text=True,encoding='utf-8',errors='replace',timeout=90)  # 执行 Git 命令，返回结果。
def value(path,*args):  # 获取 Git 命令的输出值。
    r=git(path,*args)  # 执行 Git 命令，返回结果。
    if r.returncode: raise ValueError('Git preflight command failed: '+args[0])  # 如果命令执行失败，抛出 ValueError。
    r.check_returncode()  # 检查命令执行结果是否成功。
    r.stdout=r.stdout.strip()  # 移除输出首尾的空格。
    r.stderr=r.stderr.strip()  # 移除输出首尾的空格。
    return r.stdout  # 返回命令输出。
def discover():  # 发现所有 Git 仓库。
    found=[]  # 发现的 Git 仓库列表。
    for base,dirs,files in os.walk(WORKSPACE,followlinks=False):  # 遍历工作空间下的所有目录。
        p=Path(base)  # 转换为 Path 对象。
        if '.git' in dirs or '.git' in files: found.append(p)  # 如果目录下有 .git 文件或目录，添加到发现列表。
        # 过滤出符合要求的子目录，排除符号链接和跳过的目录。
        dirs[:]=[d for d in dirs if d not in SKIP and not (p/d).is_symlink()]  # 过滤出符合要求的子目录，排除符号链接和跳过的目录。
    return sorted(set(p.resolve() for p in found))  # 返回排序后的发现列表，包含所有 Git 仓库的绝对路径。
def check(path):  # 检查 Git 仓库是否符合要求。
    path=Path(path).resolve().parent.resolve()  # 转换为绝对路径，排除符号链接。
    relative=path.relative_to(WORKSPACE).as_posix()  # 相对路径，用于在 scope.json 中查找授权的 Wiki 路径。
    review=relative in REVIEW_PATHS if REVIEW_PATHS is not None else path.name in BUSINESS  # 如果在 scope.json 中授权了该路径，或该路径是业务项目，需要审核。
    row={'name':path.name,'path':relative,'wikiReviewRequired':review}  # 初始化行数据，包含仓库名称、相对路径和是否需要审核。
    try:
        row['before']=value(path,'rev-parse','HEAD')  # 获取当前 HEAD 提交的哈希值。
        row['branch']=value(path,'branch','--show-current')  # 获取当前分支的名称。
        row['dirtyEntries']=len(value(path,'status','--porcelain').splitlines())  # 获取未提交的文件数量。
        row['dirtyEntries']=len(value(path,'status','--porcelain').splitlines())  # 获取未提交的文件数量。
        superproject=value(path,'rev-parse','--show-superproject-working-tree')  # 获取子模块的根目录。
        if superproject:  # 如果有子模块。
            row.update(repositoryKind='pinned_submodule',superproject=Path(superproject).relative_to(WORKSPACE).as_posix(),  # 更新行数据，包含子模块的相对路径。
                       eligible=False,pullStatus='skipped_pinned_submodule',wikiReviewRequired=False)  # 子模块不支持拉取，设置为已跳过。
            return row 
        row['repositoryKind']='independent_checkout'  # 仓库类型为独立检出。
        row['upstream']=value(path,'rev-parse','--abbrev-ref','@{upstream}')  # 获取上游分支的名称。
        row['aheadCount']=int(value(path,'rev-list','--count','@{upstream}..HEAD'))  # 获取上游分支与当前分支的提交数量。
        operations=[]  # 可执行的操作列表。
        for item in ['MERGE_HEAD','rebase-merge','rebase-apply','CHERRY_PICK_HEAD','REVERT_HEAD']:  # 遍历可执行的操作。
            if (path/value(path,'rev-parse','--git-path',item)).exists(): operations.append(item)  # 如果操作文件存在，添加到可执行操作列表。
        row['operations']=operations  # 更新行数据，包含可执行的操作列表。
        row['eligible']=bool(row['branch']) and not row['dirtyEntries'] and not row['aheadCount'] and not operations  # 如果分支存在，且未提交文件，且上游分支与当前分支没有提交，且没有可执行操作，可拉取。
        if not row['eligible']: row['pullStatus']='skipped_preflight'  # 如果不可拉取，设置为已跳过。
    except Exception as e:  # 捕获所有异常。
        row.update(eligible=False,pullStatus='blocked_preflight',error=type(e).__name__+': '+str(e))  # 更新行数据，包含异常信息。
    return row  
def pull(row):  
    row
def pull(row):
    if not row['eligible']: return row  # 如果不可拉取，直接返回行数据。
    try:
        r=git(WORKSPACE/row['path'],'pull','--ff-only','--no-rebase')  # 执行拉取 命令，返回结果。
        row['afterPull']=value(WORKSPACE/row['path'],'rev-parse','HEAD')  # 获取拉取后的 HEAD 提交的哈希值。
        row['pullStatus']='success' if r.returncode==0 else 'failed'  # 如果拉取成功，设置为成功；否则设置为失败。
        row['pullExitCode']=r.returncode  # 更新行数据，包含拉取命令的退出码。
    
        if r.returncode:  # 如果拉取失败。
            message=r.stderr[-2500:]  # 获取拉取命令的错误输出，最多2500个字符。
            message=re.sub(r'https?://[^\s]+','[URL suppressed]',message)
            row['error']=message
        else: row['pulledAt']=rome_iso()  # 如果拉取成功，设置拉取时间。
    except Exception as e:
        row.update(pullStatus='failed',error=type(e).__name__)
    return row

def align_review_scope(record,row):
    """Apply the current scope to existing clones without consuming their backlog."""
    required=bool(row['wikiReviewRequired']) and row.get('repositoryKind')!='pinned_submodule'  # 如果需要审核，且不是子模块。
    if required and not record.get('syncWiki') and not record.get('lastWikiReviewedSha'):  # 如果需要审核，且未同步，且未审核过。
        marker={'type':'initial_review_required'}
        if marker not in record.setdefault('pending',[]): record['pending'].append(marker)  # 如果未添加审核标记，添加到待审核列表。
    record['syncWiki']=required  # 更新行数据，包含是否需要审核。



if __name__=='__main__':  # 主函数。
    parser=argparse.ArgumentParser()  # 创建解析器。
    parser.add_argument('--run-dir',type=Path,required=True)  # 添加运行目录参数。
    parser.add_argument('--pull',action='store_true')  # 添加拉取参数。
    args=parser.parse_args()  # 解析命令行参数。
    args.run_dir.mkdir(parents=True,exist_ok=True)  # 创建运行目录，如果不存在。
    state=json.loads((ROOT/'state.json').read_text(encoding='utf-8-sig'))  # 读取状态文件。
    ROOT=args.run_dir/'state'  # 状态文件的根目录。
    save(ROOT/'state.json',state)  # 保存状态文件。
    rows=[check(p) for p in discover()]  # 检查所有仓库。
    started=rome_iso()  # 获取当前时间。
    if args.pull:  # 如果需要拉取。
        with ThreadPoolExecutor(max_workers=4) as pool: rows=list(pool.map(pull,rows))  # 并行拉取所有仓库。
        bypath={r['path']:r for r in state['repositories']}  # 按路径索引仓库。
        for row in rows:     # 遍历所有仓库。
            record=bypath.get(row['path'])  # 获取仓库记录。
            if record is None:  # 如果仓库记录不存在。
                record={'name':row['name'],'path':row['path'],'syncWiki':row['wikiReviewRequired'],  # 是否需要审核。
                        'lastWikiReviewedSha':None,'comparisonBaseSha':row.get('before'),'pending':[],'addedAt':started}  # 初始化仓库记录。
                state['repositories'].append(record)  # 添加仓库记录到状态。
                if record['syncWiki']: record['pending'].append({'type':'initial_review_required'})  # 如果需要审核，添加初始审核标记。
            align_review_scope(record,row)  # 对齐审核范围。
            row['reviewBase']=record.get('lastWikiReviewedSha')  # 获取上次审核的 SHA 值。
            row['newlyDiscovered']=record.get('addedAt')==started  # 如果是新发现的仓库。
            if row.get('repositoryKind')=='pinned_submodule':  # 如果是子模块。
                record['syncWiki']=False  # 子模块不审核。
                record['repositoryKind']='pinned_submodule'  # 子模块的仓库类型。
                               record['superproject']=row['superproject']  # 子模块的父项目。
            row['existingPending']=record.get('pending',[])  # 获取已存在的待审核列表。
            record['lastPullAttemptAt']=started  # 更新行数据，包含上次拉取尝试时间。
            record['lastPullResult']=row['pullStatus']  # 更新行数据，包含上次拉取结果。
            if row['pullStatus']=='success':  # 如果拉取成功。
                record.update(lastPullBeforeSha=row['before'],lastPulledSha=row['afterPull'],lastSuccessfulPullAt=row['pulledAt'],branch=row['branch'],upstream=row['upstream'])  # 更新行数据，包含上次拉取的 SHA 值、拉取时间、分支、上游仓库。
                if record['syncWiki'] and row['reviewBase']!=row['afterPull']:  # 如果需要审核，且上次审核的 SHA 值与拉取后的 SHA 值不同。
                    pending={'type':'source_review_required','fromSha':row['reviewBase'],'toSha':row['afterPull']}  # 新的待审核标记。
                    if pending not in record['pending']: record['pending'].append(pending)  # 如果未添加审核标记，添加到待审核列表。
        save(ROOT/'state.json',state)  # 保存状态文件。
    snapshot={'runId':args.run_dir.name,'startedAt':started,'completedAt':rome_iso(),'timezone':'Europe/Rome','repositories':rows}  # 生成快照。
    save(args.run_dir/('pull-snapshot.json' if args.pull else 'preflight.json'),snapshot)  # 保存快照。
    print(json.dumps(snapshot,ensure_ascii=True))  # 打印快照。
