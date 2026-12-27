// FrameFlow implementation inspired by rea-video's evidence -> shot -> remake workflow.
// This uses FFmpeg scene scores, not rea-video's Python detector or its accuracy claims.
const fs=require('node:fs/promises'),path=require('node:path');
const {randomUUID}=require('node:crypto');
const media=require('./media.cjs');
const {validateEdit}=require('./core.cjs');
const labels={unknown:'待确认',live_action:'实拍倾向',ai_video:'AI 生成倾向',avatar:'数字人倾向',cg_3d:'三维/动画倾向',code_render:'图文动效倾向',screen_capture:'录屏倾向',still_motion:'静图运动倾向',static_hold:'静帧倾向'};
const routes={unknown:'先确认画面来源，再选择重拍、生成或图文制作路线。',live_action:'按景别、机位与光线重新拍摄，替换为你自己的素材。',ai_video:'先准备主体参考图，再用镜头提示词生成；逐镜确认后编排。',avatar:'准备授权的人像及配音，再选择数字人服务。',cg_3d:'准备模型与材质，在三维工具中重建；也可用生成视频近似。',code_render:'整理文字、版式与运动节奏，在图文动效工具中重建。',screen_capture:'录制实际操作过程，保留真实界面素材。',still_motion:'准备原图，在剪辑工具中重建推拉或平移动画。',static_hold:'准备原图，按此镜头时长保留静帧。'};
function ranges(durationMs,events,minMs=350){
  const cuts=[0,...[...new Set(events.filter(n=>Number.isSafeInteger(n)&&n>0&&n<durationMs))].sort((a,b)=>a-b)];
  const kept=[0];for(const n of cuts.slice(1))if(n-kept.at(-1)>=minMs&&durationMs-n>=minMs)kept.push(n);
  return kept.map((startMs,i)=>({index:i+1,startMs,endMs:kept[i+1]??durationMs}));
}
function sceneEvents(text){return [...text.matchAll(/pts_time:([\d.]+)/g)].map(m=>Math.round(Number(m[1])*1000));}
function silenceEvents(text,durationMs){const result=[];let start=null;for(const m of text.matchAll(/lavfi\.silence_(start|end)=([\d.]+)/g)){const n=Math.max(0,Math.min(durationMs,Math.round(Number(m[2])*1000)));if(m[1]==='start')start=n;else if(start!==null){result.push({startMs:start,endMs:n});start=null;}}if(start!==null)result.push({startMs:start,endMs:durationMs});return result;}
function sampleTimes(shot){return [...new Set([shot.startMs,Math.floor((shot.startMs+shot.endMs)/2),shot.endMs-Math.min(80,Math.floor((shot.endMs-shot.startMs)/4))])];}
async function local(asset,directory,{threshold=.3,signal,onProgress=()=>{}}={}){
  if(asset.kind!=='video'||asset.durationMs<100||asset.durationMs>600000)throw Error('视频拆解支持 0.1 秒至 10 分钟的视频，请先裁成短片段');
  if(![.15,.3,.5].includes(threshold))throw Error('切镜灵敏度无效');
  if(await media.hash(asset.path)!==asset.sha256)throw Error('素材缺失或内容已改变，请重新导入');
  await fs.mkdir(directory,{recursive:true});onProgress('检测画面切换',0,1);
  const output=await media.run(media.ffmpeg,['-hide_banner','-nostdin','-v','error','-i',asset.path,'-an','-vf',`scale=320:-2,setpts=PTS-STARTPTS,select='gt(scene,${threshold})',metadata=print:file=-`,'-f','null','-'],{signal});
  const shots=ranges(asset.durationMs,sceneEvents(output));if(shots.length>80)throw Error('切镜超过 80 个，请降低灵敏度或先截取短片段');
  let silences=[];if(asset.hasAudio){onProgress('测量静音区间',0,shots.length);const out=await media.run(media.ffmpeg,['-hide_banner','-nostdin','-v','error','-i',asset.path,'-vn','-af','asetpts=PTS-STARTPTS,silencedetect=noise=-35dB:d=0.25,ametadata=print:file=-','-f','null','-'],{signal});silences=silenceEvents(out,asset.durationMs);}
  for(const shot of shots){
    onProgress(`提取镜头 ${shot.index}/${shots.length} 关键帧`,shot.index-1,shots.length);shot.frames=[];
    for(const [i,timeMs] of sampleTimes(shot).entries()){const file=`shot-${shot.index}-${i}.jpg`;await media.run(media.ffmpeg,['-hide_banner','-nostdin','-y','-v','error','-ss',String(timeMs/1000),'-i',asset.path,'-frames:v','1','-vf','scale=640:-2',path.join(directory,file)],{signal});shot.frames.push({file,timeMs});}
    Object.assign(shot,{title:`镜头 ${String(shot.index).padStart(2,'0')}`,method:'unknown',confidence:null,summary:'未进行语义分析；请预览原片并补充画面内容。',evidence:[`时间范围 ${shot.startMs}–${shot.endMs} 毫秒`,shot.index===1?'原片起点':`FFmpeg scene 分数超过 ${threshold} 的画面变化候选`],camera:'待确认',overlays:'待确认，尚未进行 OCR 或字幕转录',prompt:'',remake:routes.unknown,reviewed:false});
  }
  return {id:randomUUID(),assetId:asset.id,sha256:asset.sha256,name:asset.name,durationMs:asset.durationMs,width:asset.width,height:asset.height,frameRate:asset.frameRate,hasAudio:asset.hasAudio,at:new Date().toISOString(),detector:{method:'FFmpeg scene',threshold,minShotMs:350},shots,silences,limitations:['切点是画面变化候选；闪光、快速运动可能误报，渐变转场可能漏报。','关键帧只提供局部观察，不能证明完整动作或制作来源。','音频仅测量低于 -35 dB 且持续至少 0.25 秒的区间；未转录、分离人声、识别音乐或节拍。','制作方式与复刻提示词需要视觉模型或人工补充；模型判断均待复核。'],applications:[]};
}
function selectedShots(report,indices,max=80){if(!Array.isArray(indices)||!indices.length||indices.length>max||indices.some(i=>!Number.isSafeInteger(i)))throw Error(`请选择 1–${max} 个有效镜头`);const shots=report.shots.filter(s=>indices.includes(s.index));if(shots.length!==new Set(indices).size)throw Error('所选镜头已失效');return shots;}
function parseVisual(report,selected,raw){
  const value=typeof raw==='string'?JSON.parse(raw.replace(/^```(?:json)?\s*/i,'').replace(/\s*```$/,'')):raw;
  if(!value||!Array.isArray(value.shots)||value.shots.length!==selected.length)throw Error('视觉模型未返回完整镜头分析，原报告保留');
  const ids=new Set();const clean=value.shots.map(v=>{if(!selected.some(s=>s.index===v.index)||ids.has(v.index)||!Object.hasOwn(labels,v.method)||!Number.isFinite(v.confidence)||v.confidence<0||v.confidence>1)throw Error('视觉分析包含无效镜头或制作方式');ids.add(v.index);const str=(key,max)=>{if(typeof v[key]!=='string'||v[key].length>max)throw Error('视觉分析文字格式无效');return v[key];};if(!Array.isArray(v.evidence)||!v.evidence.length||v.evidence.length>8||v.evidence.some(e=>typeof e!=='string'||e.length>1000))throw Error('视觉分析缺少有效观察依据');return {index:v.index,method:v.method,confidence:v.confidence,title:str('title',100),summary:str('summary',2000),camera:str('camera',1500),overlays:str('overlays',1500),prompt:str('prompt',4000),remake:str('remake',2000),evidence:v.evidence,reviewed:false};});
  return {...report,shots:report.shots.map(s=>{const v=clean.find(v=>v.index===s.index);return v?{...s,...v,evidence:[...s.evidence,...v.evidence.map(e=>'模型观察（待复核）：'+e)]}:s;})};
}
async function enhance(report,indices,profile,directory,request){
  const selected=selectedShots(report,indices,8);if(profile.protocol!=='chat'||!profile.vision)throw Error('请选择声明支持图片输入的文本模型');
  const system=await fs.readFile(path.join(__dirname,'prompts','shot-breakdown-v1.txt'),'utf8');
  const content=[{type:'text',text:JSON.stringify({name:report.name,shots:selected.map(s=>({index:s.index,startMs:s.startMs,endMs:s.endMs,frames:s.frames.map(f=>f.timeMs)}))})}];
  for(const s of selected)for(const f of s.frames){content.push({type:'text',text:`镜头 ${s.index}，时间 ${f.timeMs} 毫秒`});content.push({type:'image_url',image_url:{url:`data:image/jpeg;base64,${(await fs.readFile(path.join(directory,f.file))).toString('base64')}`}});}
  const result=await request(profile,'/chat/completions',{method:'POST',body:JSON.stringify({...JSON.parse(profile.parameters),model:profile.model,messages:[{role:'system',content:system},{role:'user',content}],stream:false})});
  const raw=result.choices?.[0]?.message?.content;if(typeof raw!=='string'||raw.length>120000)throw Error('视觉模型未返回有效内容');
  return {...parseVisual(report,selected,raw),vision:{model:profile.model,at:new Date().toISOString(),usage:result.usage||null,cost:'未知，需供应商账单核实'}};
}
function apply(project,report,indices,target){
  const asset=project.assets.find(a=>a.id===report.assetId&&a.sha256===report.sha256);if(!asset)throw Error('原素材已改变或移除，请重新拆解');
  const shots=selectedShots(report,indices);if(!['canvas','timeline'].includes(target))throw Error('无效应用目标');
  const key=report.id+':'+target;const previous=(project.appliedBreakdowns||[]).find(x=>x.key===key);const fresh=shots.filter(s=>!previous?.indices.includes(s.index));if(!fresh.length)return {project,alreadyApplied:true};
  let clips=project.clips,creation=project.creation||{nodes:[],trash:[]};
  const node=(kind,title,instruction,patch={})=>({id:randomUUID(),kind,title,instruction,result:'',profileId:'',mode:'参考视频复刻',style:'按实际素材与证据复核',seconds:5,x:40,y:40,inputs:[],references:[],versions:[],shots:[],assetId:'',...patch});
  if(target==='timeline')clips=[...clips,...fresh.map(s=>({id:randomUUID(),assetId:asset.id,inMs:s.startMs,outMs:s.endMs,volume:1,muted:false}))];
  else {
    const startY=Math.max(40,...creation.nodes.map(n=>n.y+220));
    const script=node('script',`拆解 · ${asset.name}`,`根据参考视频的镜头结构创作自己的版本。画面来源与制作方法需要复核。\n${report.limitations.join('\n')}`,{y:startY,references:[{assetId:asset.id,purpose:'参考视频拆解',startMs:0,endMs:asset.durationMs}]});
    const board=node('storyboard','参考分镜与复刻方案',fresh.map(s=>`${s.index}. ${s.title} (${s.startMs}–${s.endMs}ms)\n${s.summary}\n${labels[s.method]}；${s.remake}`).join('\n\n').slice(0,58000),{x:400,y:startY,inputs:[script.id]});
    const video=fresh.map((s,i)=>node('video',s.title,s.prompt||`参考镜头 ${s.index}：${s.summary}\n复刻建议：${s.remake}\n请补充主体、动作与替换要求后再生成。`,{x:760+(i%4)*280,y:Math.min(19500,startY+Math.floor(i/4)*220),inputs:[board.id],assetId:asset.id,sourceInMs:s.startMs,sourceOutMs:s.endMs,seconds:Math.max(1,Math.min(120,(s.endMs-s.startMs)/1000))}));
    creation={...creation,nodes:[...creation.nodes,script,board,...video],storySequence:[...(creation.storySequence||[]),...video.map(n=>n.id)]};
  }
  const validated=validateEdit({...project,creation},{...project,clips,creation});
  return {project:{...validated,appliedBreakdowns:[...(project.appliedBreakdowns||[]).filter(x=>x.key!==key),{key,indices:[...(previous?.indices||[]),...fresh.map(s=>s.index)]}]},alreadyApplied:false};
}
const escape=s=>String(s??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
async function html(report,directory){const cards=[];for(const s of report.shots){const images=[];for(const f of s.frames)images.push(`<figure><img src="data:image/jpeg;base64,${(await fs.readFile(path.join(directory,f.file))).toString('base64')}"><figcaption>${f.timeMs} ms</figcaption></figure>`);cards.push(`<section><h2>${s.index}. ${escape(s.title)} · ${(s.startMs/1000).toFixed(2)}–${(s.endMs/1000).toFixed(2)} 秒</h2><div class="frames">${images.join('')}</div><p>${escape(s.summary)}</p><p>${escape(labels[s.method])}（待复核）</p><ul>${s.evidence.map(e=>'<li>'+escape(e)+'</li>').join('')}</ul><p>机位/运镜：${escape(s.camera)}</p><p>文字/叠加：${escape(s.overlays)}</p><p>复刻方案：${escape(s.remake)}</p><pre>${escape(s.prompt)}</pre></section>`);}
  return `<!doctype html><html lang="zh-CN"><meta charset="utf-8"><meta name="viewport" content="width=device-width"><meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; style-src 'unsafe-inline'"><title>FrameFlow 视频拆解</title><style>body{font:16px/1.7 system-ui;max-width:1100px;margin:30px auto;padding:20px;background:#101b2b;color:#e5edf8}section{padding:20px;margin:20px 0;background:#20334a;border-radius:12px}.frames{display:flex;gap:12px}figure{margin:0;flex:1;min-width:0}img{width:100%;border-radius:6px}pre{white-space:pre-wrap;overflow-wrap:anywhere}li{overflow-wrap:anywhere}h1{font-size:26px}</style><h1>${escape(report.name)} · 视频拆解</h1><p>${report.shots.length} 个候选镜头 · ${(report.durationMs/1000).toFixed(2)} 秒 · ${report.width}×${report.height}</p><ul>${report.limitations.map(l=>'<li>'+escape(l)+'</li>').join('')}</ul><p>静音候选：${escape(report.silences.map(s=>`${s.startMs}–${s.endMs} ms`).join('，')||'无')}。没有音轨：${report.hasAudio?'否':'是'}。</p>${cards.join('')}<p>拆解与复刻工作流参考 JuneYaooo/rea-video；本地实现使用 FFmpeg scene，未采用上游准确率声明。</p></html>`;
}
module.exports={labels,routes,ranges,sceneEvents,silenceEvents,sampleTimes,local,selectedShots,parseVisual,enhance,apply,html};
