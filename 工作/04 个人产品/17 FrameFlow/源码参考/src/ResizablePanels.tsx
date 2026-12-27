import React, {useEffect, useRef, useState} from 'react';

function useSavedSize(key:string, fallback:number, min:number, max:number) {
  const [size,setSize]=useState(()=>{try {const raw=localStorage.getItem(key);const n=raw===null?fallback:Number(raw);return Number.isFinite(n)?Math.max(min,Math.min(max,n)):fallback;}catch{return fallback;}});
  useEffect(()=>{try{localStorage.setItem(key,String(size));}catch{/* Layout preferences must not block editing. */}},[key,size]);
  return [size,setSize] as const;
}

function ResizeHandle({label,horizontal=false,value,min,max,onChange,onReset,style}:{label:string;horizontal?:boolean;value:number;min:number;max:number;onChange:(n:number)=>void;onReset:()=>void;style?:React.CSSProperties}) {
  const drag=useRef<{id:number;start:number;value:number}|null>(null);
  const clamp=(n:number)=>Math.round(Math.max(min,Math.min(max,n)));
  return <div className={`panel-resizer ${horizontal?'horizontal':'vertical'}`} role="separator" tabIndex={0} aria-label={label} aria-orientation={horizontal?'horizontal':'vertical'} aria-valuenow={Math.round(value)} aria-valuemin={min} aria-valuemax={Math.round(max)} title={`${label}：拖动调整，双击恢复默认大小`} style={style}
    onPointerDown={e=>{if(e.button!==0)return;e.preventDefault();e.stopPropagation();drag.current={id:e.pointerId,start:horizontal?e.clientY:e.clientX,value};e.currentTarget.setPointerCapture(e.pointerId);}}
    onPointerMove={e=>{const d=drag.current;if(!d||d.id!==e.pointerId)return;const delta=(horizontal?e.clientY:e.clientX)-d.start;onChange(clamp(d.value+(horizontal||label.includes('右侧')?-delta:delta)));}}
    onPointerUp={e=>{drag.current=null;if(e.currentTarget.hasPointerCapture(e.pointerId))e.currentTarget.releasePointerCapture(e.pointerId);}}
    onPointerCancel={()=>{drag.current=null;}} onLostPointerCapture={()=>{drag.current=null;}}
    onDoubleClick={e=>{e.stopPropagation();onReset();}}
    onKeyDown={e=>{const direction=e.key==='ArrowLeft'||e.key==='ArrowUp'?-1:e.key==='ArrowRight'||e.key==='ArrowDown'?1:0;if(direction){e.preventDefault();onChange(clamp(value+direction*(horizontal||label.includes('右侧')?-1:1)*(e.shiftKey?40:10)));}else if(e.key==='Home'){e.preventDefault();onReset();}}}><span/></div>;
}

export function ResizableColumns({id,className,collapsed=false,leftDefault,rightDefault,children}:{id:string;className:string;collapsed?:boolean;leftDefault:number;rightDefault:number;children:React.ReactNode}) {
  const [left,setLeft]=useSavedSize(`frameflow.layout.${id}.left`,leftDefault,175,500);
  const [right,setRight]=useSavedSize(`frameflow.layout.${id}.right`,rightDefault,245,560);
  const ref=useRef<HTMLDivElement>(null),[width,setWidth]=useState(0);
  useEffect(()=>{const element=ref.current!;const observer=new ResizeObserver(()=>{if(element.clientWidth)setWidth(element.clientWidth);});observer.observe(element);return ()=>observer.disconnect();},[]);
  // Keep a usable canvas/preview when the window becomes narrower than the saved layout.
  const room=Math.max(420,(width||1500)-300), extra=Math.max(0,left-175)+(collapsed?0:Math.max(0,right-245));
  const ratio=extra?Math.min(1,(room-(collapsed?175:420))/extra):1;
  const visibleLeft=175+(left-175)*ratio,visibleRight=245+(right-245)*ratio;
  const style={gridTemplateColumns:collapsed?`${visibleLeft}px minmax(300px,1fr)`:`${visibleLeft}px minmax(300px,1fr) ${visibleRight}px`} as React.CSSProperties;
  return <div ref={ref} className={`${className} resizable-columns`} style={style}>{children}
    <ResizeHandle label="左侧面板宽度" value={visibleLeft} min={175} max={Math.max(175,Math.min(500,(width||1500)-300-(collapsed?0:visibleRight)))} onChange={setLeft} onReset={()=>setLeft(leftDefault)} style={{left:visibleLeft}}/>
    {!collapsed&&<ResizeHandle label="右侧面板宽度" value={visibleRight} min={245} max={Math.max(245,Math.min(560,(width||1500)-300-visibleLeft))} onChange={setRight} onReset={()=>setRight(rightDefault)} style={{right:visibleRight}}/>}
  </div>;
}

export function ResizableTimeline({children}:{children:React.ReactNode}) {
  const [height,setHeight]=useSavedSize('frameflow.layout.timeline.height',245,130,700);
  const ref=useRef<HTMLElement>(null),[available,setAvailable]=useState(700);
  useEffect(()=>{const parent=ref.current!.parentElement!;const observer=new ResizeObserver(()=>{if(parent.clientHeight)setAvailable(Math.max(130,parent.clientHeight-330));});observer.observe(parent);return ()=>observer.disconnect();},[]);
  const visible=Math.min(height,available);
  return <section ref={ref} className="timeline resizable-timeline" style={{height:visible}}><ResizeHandle label="时间线高度" horizontal value={visible} min={130} max={Math.min(700,available)} onChange={setHeight} onReset={()=>setHeight(245)}/>{children}</section>;
}
