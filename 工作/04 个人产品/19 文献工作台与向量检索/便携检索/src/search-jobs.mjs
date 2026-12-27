import crypto from 'node:crypto';
import {fulltextSearch} from './store.mjs';
const jobs=new Map(),ttlMs=10*60*1000,maxJobs=8,maxActive=2;
let closing=false;
function prune(){const now=Date.now();for(const [id,j] of jobs)if(j.finishedAt&&now-j.finishedAt>ttlMs)jobs.delete(id);}
function view(j){return {ok:true,jobId:j.id,status:j.status,query:j.query,collection:j.collection,progress:j.progress,createdAt:j.createdAt,finishedAt:j.finishedAt||null,...(j.result?{result:j.result}:{}),...(j.error?{error:j.error}:{}),note:['queued','running'].includes(j.status)?'检索在后台进行，请稍后再次调用 zvec_search_status；短请求返回不代表检索已完成。':undefined};}
export function searchJobStats(){prune();return {active:[...jobs.values()].filter(j=>!j.finishedAt).length,retained:jobs.size};}
export function startSearchJob({query,collection='all',topk=20}={}){
 if(closing)throw new Error('检索服务正在停止');
 query=String(query||'').trim();if(!query||query.length>10000)throw new Error('请输入1至10000字符的检索词');
 prune();if(searchJobStats().active>=maxActive)throw new Error('后台检索任务已满，请等待或取消现有任务');
 while(jobs.size>=maxJobs){const oldest=[...jobs.values()].find(j=>j.finishedAt);if(!oldest)throw new Error('后台检索任务已满');jobs.delete(oldest.id);}
 const controller=new AbortController(),id=crypto.randomUUID(),j={id,query,collection,createdAt:Date.now(),status:'queued',progress:{scanned:0},controller};jobs.set(id,j);
 j.task=Promise.resolve().then(async()=>{
  j.status='running';
  try{j.result=await fulltextSearch({query,collection,topk:Math.max(1,Math.min(50,Number(topk)||20)),backgroundJob:true,
    signal:AbortSignal.any([controller.signal,AbortSignal.timeout(10*60*1000)]),onProgress:progress=>{j.progress=progress;}});j.status='completed';}
  catch(error){j.error=error.message;j.status=controller.signal.aborted?'cancelled':'failed';}
  finally{j.finishedAt=Date.now();}
 });return view(j);
}
export function getSearchJob(id){prune();const j=jobs.get(String(id));if(!j)throw new Error('检索任务不存在或已过期（服务重启也会清除临时任务）');return view(j);}
export function cancelSearchJob(id){const j=jobs.get(String(id));if(!j)throw new Error('检索任务不存在或已过期');if(!j.finishedAt){j.controller.abort(new Error('后台检索已取消'));j.status='cancelling';}return view(j);}
export async function stopSearchJobs(){closing=true;for(const j of jobs.values())if(!j.finishedAt)j.controller.abort(new Error('服务正在安全停止'));await Promise.allSettled([...jobs.values()].map(j=>j.task));}
