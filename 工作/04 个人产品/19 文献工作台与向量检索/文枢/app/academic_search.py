"""Indexed academic retrieval shared by HTTP and MCP; legacy queries stay compatible.

The FTS tables are rebuildable projections, never the source of documents/vectors.
Chinese characters are positional tokens; Latin words retain word boundaries.
"""
import hashlib
import json
import math
import re
import time
import unicodedata
from typing import Literal

from pydantic import BaseModel, ConfigDict, Field, model_validator

from .citations import citation
from .resultsets import ResultSets, complete_search, search_scope
from .store import uid, now
from .index_inventory import INDEX_METADATA_FIELDS


class AcademicInput(BaseModel):
    model_config = ConfigDict(extra='forbid', strict=True)
    query: str = Field(default='', max_length=4000)
    collection_id: str = 'default'
    mode: Literal['keyword','fulltext','semantic','hybrid'] = 'keyword'
    keyword_query: str = Field(default='', max_length=4000)
    semantic_query: str = Field(default='', max_length=4000)
    query_preprocess: Literal['none','trim','collapse_whitespace'] = 'none'
    keyword_logic: Literal['AND','OR'] = 'AND'
    match_mode: Literal['exact','prefix'] = 'exact'
    expansions: dict[str,list[str]] = Field(default_factory=dict)
    fields: list[Literal['title','abstract','body','metadata']] = Field(default_factory=lambda:['title','abstract','body','metadata'])
    filters: dict[str,str] = Field(default_factory=dict)
    sort_by: Literal['relevance','year_desc','year_asc','title'] = 'relevance'
    search_order: Literal['keyword_then_semantic','semantic_then_keyword'] = 'keyword_then_semantic'
    keyword_mode: Literal['filter','boost'] = 'filter'
    candidate_scope: Literal['chunks','documents'] = 'chunks'
    candidate_limit: int = Field(default=0, ge=0, le=1000000)
    keyword_weight: float = Field(default=0.5, ge=0, le=1)
    semantic_weight: float = Field(default=0.5, ge=0, le=1)
    result_mode: Literal['documents','chunks'] = 'documents'
    limit: int = Field(default=0, ge=0, le=1000000)
    page_size: int = Field(default=50, ge=1, le=1000)
    offset: int = Field(default=0, ge=0)
    cursor: str = ''
    result_id: str = ''
    include_context: bool = False
    context_mode: Literal['summary','expanded','section'] = 'summary'
    context_window: int = Field(default=1, ge=0, le=20)

    @model_validator(mode='after')
    def validate_query(self):
        if not self.fields or len(self.fields)>4 or len(set(self.fields))!=len(self.fields):raise ValueError('请选择不重复的可检索字段')
        if any(not indexed_text(k) or len(k)>200 or any(not indexed_text(x) for x in v) for k,v in self.expansions.items()):raise ValueError('扩展词须包含文字或数字，键名不超过200字符')
        if self.mode=='fulltext':
            if self.fields not in (['body'],['title','abstract','body','metadata']):raise ValueError('全文模式只检索正文；请将fields设为body或省略')
            self.fields=['body']
        allowed={'author','year','dynasty','place','folder','file_type','source','source_type','tags','tag','topic_id','status','favorite','people','institutions','keywords','publication_date','year_from','year_to'}
        if set(self.filters)-allowed:raise ValueError('包含不支持的筛选字段')
        if any(k in self.filters and self.filters[k] and not re.fullmatch(r'\d{4}',self.filters[k]) for k in ('year_from','year_to')):raise ValueError('年份范围须填写四位年份')
        if self.filters.get('year_from') and self.filters.get('year_to') and self.filters['year_from']>self.filters['year_to']:raise ValueError('起始年份不能晚于结束年份')
        if not self.result_id:
            if self.mode in ('keyword','fulltext','hybrid') and not (self.keyword_query or self.query).strip():
                raise ValueError('请输入关键词；双引号表示短语')
            if self.mode in ('semantic','hybrid') and not (self.semantic_query or self.query).strip():
                raise ValueError('请输入自然语言语义查询')
        if self.keyword_weight+self.semantic_weight<=0:raise ValueError('评分权重之和须大于0')
        if len(self.expansions)>50 or any(len(v)>10 or any(not x.strip() or len(x)>200 for x in v) for v in self.expansions.values()):
            raise ValueError('词扩展最多50组，每组10个非空且不超过200字符的词')
        return self


def normalize(text):
    return unicodedata.normalize('NFKC',str(text)).casefold()


def tokens(text):
    return re.findall(r'[\u3400-\u9fff]|[^\W_]+',normalize(text),re.UNICODE)


def indexed_text(text):
    # Alternation must consume Chinese characters before Latin/digit runs.
    return ' '.join(re.findall(r'[\u3400-\u9fff]|[^\W_\u3400-\u9fff]+',normalize(text),re.UNICODE))


def query_terms(query,logic):
    raw=re.findall(r'"([^"\n]+)"|(\S+)',query)
    terms=[];operators=set()
    for quoted,plain in raw:
        if not quoted and plain.upper() in ('AND','OR'):operators.add(plain.upper());continue
        term=quoted or plain
        if len(term)>200:raise ValueError('单个词或短语最长200字符')
        if not indexed_text(term):raise ValueError('检索词需要至少一个文字或数字')
        terms.append(term)
    if len(operators)>1:raise ValueError('暂不支持混合AND/OR表达式；请选择一种逻辑或拆分检索')
    if not terms or len(terms)>50:raise ValueError('请输入1–50个词或双引号短语')
    if query.count('"')%2:raise ValueError('短语引号未闭合')
    return list(dict.fromkeys(terms)),next(iter(operators),logic)


def fts_expression(term,prefix=False):
    value=indexed_text(term).split()
    if prefix:
        return ' + '.join('"'+t.replace('"','""')+'"*' for t in value)
    return '"'+' '.join(value).replace('"','""')+'"'


class AcademicSearch:
    def __init__(self,s,allowed=None):self.s=s;self.allowed=allowed or []

    def authorize(self,collection_id):
        if self.allowed and collection_id not in self.allowed:raise ValueError('该文献库未开放给MCP')
        if not self.s.get('collection',collection_id):raise ValueError('文献库不存在')

    def ensure_index(self,docs):
        """Incremental/version-aware projection. Each document publishes atomically."""
        s=self.s
        from .index_inventory import schema,layer_state,document_signature
        schema(s)
        try:
            with s.lock:
                s.db.executescript('''CREATE TABLE IF NOT EXISTS academic_index_docs(id TEXT PRIMARY KEY,signature TEXT);
                    CREATE TABLE IF NOT EXISTS academic_index_cuts(document_id TEXT,chunk_id TEXT,cut INTEGER,PRIMARY KEY(document_id,chunk_id));
                    CREATE VIRTUAL TABLE IF NOT EXISTS academic_fts USING fts5(
                    document_id UNINDEXED,chunk_id UNINDEXED,title,abstract,body,metadata,tokenize='unicode61');''')
                known=dict(s.db.execute('SELECT id,signature FROM academic_index_docs').fetchall())
                counts=dict(s.db.execute('SELECT document_id,count(*) FROM academic_fts GROUP BY document_id').fetchall())
                cut_counts=dict(s.db.execute('SELECT document_id,count(*) FROM academic_index_cuts GROUP BY document_id').fetchall())
            rebuilt=0
            for d in docs:
                signature=document_signature(d)
                if not (s.root/d['text_path']).is_file():raise ValueError('保存的原文副本不可用，不能把未覆盖文献当成未命中；请检查数据目录或恢复备份')
                if known.get(d['id'])==signature and counts.get(d['id'],0)==d.get('chunk_count',0) and cut_counts.get(d['id'],0)==d.get('chunk_count',0):continue
                for layer in ('keyword','fulltext'):layer_state(s,d,layer,'processing')
                meta=' '.join(str(d.get(k,'')) for k in INDEX_METADATA_FIELDS)
                with s.lock:
                    try:
                        s.db.execute('DELETE FROM academic_fts WHERE document_id=?',(d['id'],))
                        s.db.execute('DELETE FROM academic_index_cuts WHERE document_id=?',(d['id'],))
                        batch=[];cuts=[]
                        for c in s.iter_document_chunks(d):
                            # Overlap captures phrases crossing a split, without reading a whole paper.
                            body=s.text(d,c['char_start'],min(12400,c['char_end']-c['char_start']+200))
                            batch.append((d['id'],c['id'],indexed_text(d.get('title','')),indexed_text(d.get('abstract','')),indexed_text(body),indexed_text(meta)))
                            cuts.append((d['id'],c['id'],len(indexed_text(c['text_original']))))
                            if len(batch)==256:
                                s.db.executemany('INSERT INTO academic_fts VALUES(?,?,?,?,?,?)',batch);batch=[]
                                s.db.executemany('INSERT INTO academic_index_cuts VALUES(?,?,?)',cuts);cuts=[]
                        s.db.executemany('INSERT INTO academic_fts VALUES(?,?,?,?,?,?)',batch)
                        s.db.executemany('INSERT INTO academic_index_cuts VALUES(?,?,?)',cuts)
                        s.db.execute('INSERT OR REPLACE INTO academic_index_docs VALUES(?,?)',(d['id'],signature));s.db.commit();rebuilt+=1
                        for layer in ('keyword','fulltext'):layer_state(s,d,layer,'completed',d.get('chunk_count',0))
                    except Exception as exc:
                        s.db.rollback()
                        for layer in ('keyword','fulltext'):layer_state(s,d,layer,'failed',error='派生索引构建失败，请检查原文副本与索引完整性')
                        raise
            return rebuilt
        except Exception as exc:
            raise ValueError('全文索引建立或读取失败；未降级到语义或字符串扫描：'+str(exc)[:200]) from exc

    def lexical(self,request,docs):
        terms,logic=query_terms(request.keyword_query or request.query,request.keyword_logic)
        ids={d['id'] for d in docs};groups=[];hits={};scores={}
        for term in terms:
            alternatives=list(dict.fromkeys([term,*request.expansions.get(term,[])]))
            expression=' OR '.join('('+fts_expression(t,request.match_mode=='prefix')+')' for t in alternatives)
            expression=('body' if request.mode=='fulltext' else '{'+' '.join(request.fields)+'}')+' : ('+expression+')'
            group=set()
            selected_fields=request.fields
            highlights=','.join(f'highlight(academic_fts,{column},char(1),char(2))' for column in (2,3,4,5) if ('title','abstract','body','metadata')[column-2] in selected_fields)
            with self.s.lock:
                rows=self.s.db.execute('SELECT document_id,chunk_id,bm25(academic_fts,0,0,3,2,1,1),'
                    '(SELECT cut FROM academic_index_cuts WHERE document_id=academic_fts.document_id AND chunk_id=academic_fts.chunk_id),'+highlights+
                    ' FROM academic_fts WHERE academic_fts MATCH ?',(expression,)).fetchall()
            for did,cid,score,cut,*marked in rows:
                if did not in ids:continue
                # The forward window supports phrases crossing a split. A hit starting
                # solely in the next chunk must not make this chunk a candidate.
                matched=False
                for field,value in zip((f for f in ('title','abstract','body','metadata') if f in selected_fields),marked):
                    start=value.find('\x01')
                    if start>=0 and (field!='body' or cut is not None and start<cut):matched=True;break
                if not matched:continue
                key=(did,cid);group.add(key);hits.setdefault(key,[]).append(term);scores[key]=scores.get(key,0)+max(0,-float(score))
            groups.append(group)
        if request.mode=='fulltext' or (request.mode=='keyword' and request.result_mode=='documents') or (request.mode=='hybrid' and request.candidate_scope=='documents'):
            docgroups=[{x[0] for x in g} for g in groups]
            selected=set.intersection(*docgroups) if logic=='AND' else set.union(*docgroups)
            keys={key for g in groups for key in g if key[0] in selected}
        else:keys=set.intersection(*groups) if logic=='AND' else set.union(*groups)
        return keys,hits,scores,terms,logic

    def context(self,document_id,chunk_id,mode='summary',window=1,expected_version=''):
        d=self.s.get('document',document_id)
        if not d:raise ValueError('文献不存在或已删除')
        if expected_version and expected_version!=d['version']:raise ValueError('文献版本已变化，请重新检索')
        self.authorize(d['collection_id']);c=self.s.chunk(d,chunk_id)
        if not c:raise ValueError('当前版本没有该片段，请重新检索')
        if mode not in ('summary','expanded','section') or type(window) is not int or not 0<=window<=20:raise ValueError('上下文范围无效')
        a,b=c['char_start'],c['char_end'];section=c.get('heading_path') or []
        if mode=='section' and section:
            starts=[int(x['offset']) for x in d.get('outline',[]) if x.get('path',[])==section and x['offset']<=a]
            start=max(starts) if starts else a
            ends=[int(x['offset']) for x in d.get('outline',[]) if x['offset']>a and len(x.get('path',[]))<=len(section)]
            end=min(ends) if ends else d['total_chars']
            a=max(start,c['char_start']-5000) if end-start>20000 else start
            b=min(end,a+20000);coverage='章节范围' if a==start and b==end else '章节内包含命中片段的20000字符窗口；其余请按字符位置继续读取'
        elif mode=='expanded':
            with self.s.lock:
                before=self.s.db.execute('SELECT start FROM chunks WHERE document_id=? AND version=? AND start<? ORDER BY start DESC LIMIT ?',(d['id'],d['version'],a,window)).fetchall()
                after=self.s.db.execute('SELECT end FROM chunks WHERE document_id=? AND version=? AND start>? ORDER BY start LIMIT ?',(d['id'],d['version'],a,window)).fetchall()
            a=min([a,*[x[0] for x in before]]);b=max([b,*[x[0] for x in after]]);b=min(b,a+20000)
            coverage='相邻片段连续原文，最多20000字符'
        else:a=max(0,a-150);b=min(d['total_chars'],b+150);coverage='命中片段及前后各150字符；无章节信息时不宣称完整章节'
        text=self.s.text(d,a,b-a)
        return {'document_id':d['id'],'chunk_id':c['id'],'version':d['version'],'title':d['title'],
            'metadata':{k:d.get(k) or None for k in ('author','year','publication_date','source','source_type','publisher','filename')},
            'matched_text':c['text_original'],'context_before':text[:max(0,c['char_start']-a)],
            'context_after':text[max(0,c['char_end']-a):],'text':text,'char_start':a,'char_end':b,
            'section_title':' › '.join(section) or None,'heading_path':section,'page_start':c.get('page_start') if c.get('page_start') is not None else c.get('page_label') or None,
            'page_end':c.get('page_end'),'source_location':f"字符[{a},{b})",'coverage':coverage,'has_more':b<d['total_chars'],
            'citation':citation(d,c)}

    def decorate(self,item,d,hits,request):
        c=dict(item);c.pop('text_embedding',None);terms=hits or [];fields={};ranges=[]
        if request.mode!='semantic' and terms:
            body=normalize(c.get('text_original',''))
            field_text={'title':d.get('title',''),'abstract':d.get('abstract',''),'metadata':' '.join(str(d.get(k,'')) for k in INDEX_METADATA_FIELDS)}
            meta=normalize(' '.join(str(value) for key,value in field_text.items() if key in request.fields))
            matches=lambda text:all(any(normalize(alt) in text for alt in [term,*request.expansions.get(term,[])]) for term in terms)
            if 'body' in request.fields and not matches(body) and not matches(meta):
                c={**c,'text_original':self.s.text(d,c['char_start'],c['char_end']-c['char_start']+200)}
        for field,text in ([('title',d.get('title','')),('abstract',d.get('abstract','')),('metadata',' '.join(str(d.get(k,'')) for k in INDEX_METADATA_FIELDS)),('body',c.get('text_original',''))] if terms else []):
            if field not in request.fields:continue
            found=[];parts=[];positions=[]
            for offset,char in enumerate(str(text)):
                part=normalize(char);parts.append(part);positions.extend([offset]*len(part))
            normalized=''.join(parts)
            token_parts=[];token_positions=[]
            for token in re.finditer(r'[\u3400-\u9fff]|[^\W_\u3400-\u9fff]+',normalized,re.UNICODE):
                if token_parts:token_parts.append(' ');token_positions.append(0)
                token_parts.append(token.group());token_positions.extend(positions[token.start():token.end()])
            token_text=''.join(token_parts)
            for term in terms:
                alternatives=[term,*request.expansions.get(term,[])]
                for alternative in alternatives:
                    words=indexed_text(alternative).split()
                    expression=' '.join(re.escape(word)+(r'\S*' if request.match_mode=='prefix' else '') for word in words)
                    for match in re.finditer(r'(?<!\S)'+expression+r'(?!\S)',token_text):
                        found.append(term)
                        if field=='body' and len(ranges)<100:ranges.append({'term':term,'char_start':c['char_start']+token_positions[match.start()],'char_end':c['char_start']+token_positions[match.end()-1]+1})
            if found:fields[field]=list(dict.fromkeys(found))
        start=max(0,min((x['char_start']-c['char_start'] for x in ranges),default=0)-200)
        snippet=c.get('text_original','')[start:start+1400]
        return {**c,'chunk_id':c['id'],'document_id':d['id'],'title':d['title'],'authors':[d['author']] if d.get('author') else [],
            'author':d.get('author',''),'publication_year':(re.search(r'\d{4}',d.get('publication_date') or '').group() if re.search(r'\d{4}',d.get('publication_date') or '') else None),'source':d.get('source') or None,
            'page_start':c.get('page_start') if c.get('page_start') is not None else c.get('page_label') or None,'page_end':c.get('page_end'),'section_title':' › '.join(c.get('heading_path') or []) or None,
            'source_location':f"字符[{c['char_start']+start},{c['char_start']+start+len(snippet)})",'matched_keywords':terms,'matched_fields':fields,
            'matched_ranges':ranges,'matched_text':snippet,'text_original':snippet,
            'snippet_start':c['char_start']+start,'snippet_end':c['char_start']+start+len(snippet),
            'context_before':'','context_after':'','citation':citation(d,c),'index_version':d['version'],
            'index_status':{'vector_catalog_state':d.get('status'),'text_index':'completed' if request.mode!='semantic' else 'not_requested','version':d['version']}}

    def response(self,page,request,requested_limit=None):
        meta=page['metadata'];items=page['items']
        # Recheck visibility and versions on every continuation, not just its first page.
        _,_,scope=search_scope(self.s,{'collection_id':meta['collection_id'],'filters':meta['request'].get('filters',{})})
        if scope!=meta['source_scope']:raise ValueError('结果材料版本或筛选范围已变化，请重新检索')
        if request.include_context:
            for item in items:item.update({k:v for k,v in self.context(item['document_id'],item['id'],request.context_mode,request.context_window,item['index_version']).items() if k in ('context_before','context_after','coverage')})
        return {**meta,**{k:v for k,v in page.items() if k not in ('items','metadata','limit')},'results':items,'items':items,
            'returned':len(items),'total_kind':'exact_matching_results','complete':meta.get('coverage_complete',True) and not meta.get('candidate_truncated',False),'processing_complete':True,'page_size':request.page_size,
            'requested_limit':requested_limit if requested_limit is not None else meta['request']['limit'],
            'performance':{**meta['performance'],'page_returned':len(items)}}

    def search(self,value,record_history=True):
        request=AcademicInput(**value);self.authorize(request.collection_id);s=self.s;rs=ResultSets(s)
        if request.result_id:
            info=rs.describe(request.result_id)
            if info['kind']!='academic_search':raise ValueError('该结果集不是学术检索结果')
            self.authorize(info['metadata']['collection_id'])
            if request.collection_id!=info['metadata']['collection_id']:raise ValueError('结果集与文献库不一致')
            return self.response(rs.page(request.result_id,request.cursor,request.page_size,request.offset),request)
        started=time.perf_counter();collection,docs,scope=search_scope(s,request.model_dump());bydoc={d['id']:d for d in docs}
        lex={};hits={};terms=[];keys=set();logic=request.keyword_logic;rebuilt=0
        semantic_first=request.mode=='hybrid' and request.search_order=='semantic_then_keyword'
        if request.mode!='semantic' and not semantic_first:
            rebuilt=self.ensure_index(docs);keys,hits,lex,terms,logic=self.lexical(request,docs)
        lexical_ms=(time.perf_counter()-started)*1000
        selected=set(keys);first_candidates=None;candidate_truncated=False
        def bounded(keys,score):
            nonlocal candidate_truncated
            ordered=sorted(keys,key=lambda k:(-score.get(k,0),k))
            if request.candidate_limit and len(ordered)>request.candidate_limit:
                candidate_truncated=True;ordered=ordered[:request.candidate_limit]
            return set(ordered)
        if request.mode=='hybrid' and request.search_order=='keyword_then_semantic':
            first_candidates=bounded(keys,lex)
            if request.candidate_scope=='documents':
                selected_docs={k[0] for k in first_candidates}
                selected={(d['id'],c['id']) for d in docs if d['id'] in selected_docs for c in s.iter_document_chunks(d)}
            else:selected=first_candidates
        semantic={};semantic_rows={};semantic_ms=0.
        if request.mode in ('semantic','hybrid') and not (request.mode=='hybrid' and not semantic_first and not selected):
            if collection['profile']['provider']=='hash':raise ValueError('当前库使用哈希模型，语义与混合检索需要真正的嵌入模型；未静默降级')
            t=time.perf_counter();identifier=uid()
            # Reuses the verified exact Chroma scoring path and active-version validation.
            effective=request.semantic_query or request.query
            if request.query_preprocess=='trim':effective=effective.strip()
            elif request.query_preprocess=='collapse_whitespace':effective=' '.join(effective.split())
            semantic_request={'collection_id':request.collection_id,'query':effective,'mode':'semantic','filters':request.filters,'_summary_only':True}
            if request.mode=='hybrid' and request.search_order=='keyword_then_semantic':semantic_request['_candidate_keys']=[list(x) for x in selected]
            complete_search(s,{'id':identifier,'payload':{'query':semantic_request,'record_history':False}},lambda:None,lambda **kw:None)
            try:
                cursor=''
                while True:
                    page=rs.page(identifier,cursor,limit=512)
                    for row in page['items']:
                        if row['similarity'] is None:continue
                        key=(row['document_id'],row['id']);semantic[key]=row['similarity'];semantic_rows[key]=row
                    if not page['has_more']:break
                    cursor=page['next_cursor']
            finally:
                with s.lock:
                    s.db.execute('DELETE FROM result_items WHERE result_id=?',(identifier,));s.db.execute('DELETE FROM result_sets WHERE id=?',(identifier,));s.db.commit()
            semantic_ms=(time.perf_counter()-t)*1000
            if request.mode=='semantic':selected=set(semantic)
            elif request.search_order=='semantic_then_keyword':
                first_candidates=bounded(set(semantic),semantic)
                tick=time.perf_counter();rebuilt=self.ensure_index(docs);keys,hits,lex,terms,logic=self.lexical(request,docs)
                lexical_ms+=(time.perf_counter()-tick)*1000
                selected=first_candidates & keys if request.keyword_mode=='filter' else first_candidates
            # Strict filtering applies at the explicitly selected unit.
            if request.mode=='hybrid' and request.search_order=='keyword_then_semantic':
                selected&=set(semantic)
        maxlex=max(lex.values(),default=1) or 1
        weight=request.keyword_weight+request.semantic_weight;rows=[]
        for key in selected:
            d=bydoc[key[0]];c=semantic_rows.get(key) or s.chunk(d,key[1])
            if not c:raise ValueError('当前文本索引与片段不一致，请重新索引')
            item=self.decorate(c,d,hits.get(key,[]),request)
            keyword_score=lex.get(key,0)/maxlex if request.mode!='semantic' else None
            semantic_score=semantic.get(key);normalized=(max(-1.,min(1.,semantic_score))+1)/2 if semantic_score is not None else None
            final=(request.keyword_weight*(keyword_score or 0)+request.semantic_weight*(normalized or 0))/weight if request.mode=='hybrid' else semantic_score if request.mode=='semantic' else keyword_score
            reasons=[('全文索引正文命中' if request.mode=='fulltext' else '关键词索引命中')+': '+', '.join(hits[key])] if key in hits else []
            if semantic_score is not None:reasons.append('当前版本Chroma向量精确余弦评分；不是准确率')
            item.update(keyword_score=keyword_score,semantic_score=semantic_score,final_score=final,score=final,similarity=semantic_score,
                keyword_matches=len(hits.get(key,[])),match_reasons=reasons,reason='；'.join(reasons),search_strategy={'order':request.search_order,'keyword_mode':request.keyword_mode,'candidate_scope':request.candidate_scope})
            rows.append(item)
        rows.sort(key=lambda x:(-x['final_score'],x['document_id'],x['id']))
        all_hits=rows
        if request.result_mode=='documents':
            grouped={}
            for row in rows:
                if row['document_id'] not in grouped:grouped[row['document_id']]={**row,'other_hits':[],'hit_count':0}
                grouped[row['document_id']]['hit_count']+=1
                if len(grouped[row['document_id']]['other_hits'])<20:grouped[row['document_id']]['other_hits'].append({'chunk_id':row['id'],'score':row['score'],'source_location':row['source_location']})
            rows=list(grouped.values())
        if request.sort_by=='title':rows.sort(key=lambda x:(normalize(x['title']),x['document_id'],x['id']))
        elif request.sort_by.startswith('year'):
            def year(row):
                match=re.search(r'\d{4}',str(row.get('publication_year') or ''));return int(match.group()) if match else None
            rows.sort(key=lambda x:(year(x) is None,(-(year(x) or 0) if request.sort_by=='year_desc' else year(x) or 0),x['document_id'],x['id']))
        matched=len(rows);rows=rows[:request.limit] if request.limit else rows
        if search_scope(s,request.model_dump())[2]!=scope:raise ValueError('检索期间文献版本变化，请重新检索')
        meta={'query':request.query,'search_mode':request.mode,'collection_id':request.collection_id,'source_scope':scope,'documents':scope['documents'],'collection_ids':[request.collection_id],
            'request':request.model_dump(),'search_strategy':{'order':request.search_order if request.mode=='hybrid' else None,'keyword_mode':request.keyword_mode if request.mode=='hybrid' else None,'candidate_scope':request.candidate_scope,'keyword_logic':logic},
            'requested_limit':request.limit,'recalled_chunks':len(semantic) if semantic else len(keys),'filtered_chunks':len(selected),'matching_results':matched,'target_results':len(rows),
            'candidate_truncated':candidate_truncated,'first_stage_candidates':len(first_candidates) if first_candidates is not None else None,
            'warning':'第一阶段候选上限已生效，结果不代表未进入候选范围的资料' if candidate_truncated else None,
            'score_label':'归一化加权相关分' if request.mode=='hybrid' else '余弦相似度（不是准确率）' if request.mode=='semantic' else '归一化BM25相关分',
            'performance':{'elapsed_ms':round((time.perf_counter()-started)*1000,2),'lexical_ms':round(lexical_ms,2),'semantic_ms':round(semantic_ms,2),'indexed_documents':rebuilt}}
        from .index_inventory import inventory
        coverage=inventory(s,request.collection_id,self.allowed,limit=1,filters=request.filters)
        meta['index_coverage']={k:coverage[k] for k in ('total_documents','coverage','vector_check')}
        meta['warnings']=[meta['warning']] if meta.get('warning') else []
        missing=coverage['total_documents']-coverage['coverage']['vector']['completed']
        if request.mode in ('semantic','hybrid') and missing:meta['warnings'].append(f'{missing}篇文献的向量状态未完成；未命中不等于已经覆盖')
        raw_missing=coverage['coverage']['raw_text']['failed']
        if raw_missing:meta['warnings'].append(f'{raw_missing}篇文献的原文副本不可用；已有片段可追溯但全文上下文不完整')
        if request.mode=='hybrid' and not semantic_first and not selected:meta['warnings'].append('词索引候选为空，未请求查询向量')
        meta['total_relation']='eq';meta['coverage_complete']=(not missing if request.mode in ('semantic','hybrid') else True) and not raw_missing
        identifier=uid();hit_id=identifier;selected_docs={row['document_id'] for row in rows}
        if len(all_hits)!=len(rows):
            hit_id=identifier+':hits'
            rs.save('academic_hits',(row for row in all_hits if row['document_id'] in selected_docs),{**meta,'parent_result_id':identifier},hit_id)
        meta['hit_result_id']=hit_id
        rs.save('academic_search',rows,meta,identifier)
        if record_history:
            s.put('history',identifier,{'id':identifier,'query':request.query,'keywords':request.keyword_query,'mode':request.mode,
                'collection_id':request.collection_id,'time':now(),'count':len(rows),'result_ref':identifier,'parameters':request.model_dump()})
        s.event('学术检索 '+request.mode+': '+str(matched)+' 条；'+str(meta['performance']['elapsed_ms'])+' ms')
        return self.response(rs.page(identifier,limit=request.page_size,offset=request.offset),request)


def install(app,get_store):
    @app.post('/api/academic/search')
    def search(body:AcademicInput):return AcademicSearch(get_store()).search(body.model_dump())

    @app.get('/api/academic/context/{document_id}/{chunk_id}')
    def context(document_id:str,chunk_id:str,mode:str='summary',window:int=1,expected_version:str=''):
        return AcademicSearch(get_store()).context(document_id,chunk_id,mode,window,expected_version)


def mcp_tools():
    common=AcademicInput.model_json_schema();properties=common['properties']
    tools=[]
    for mode in ('keyword','fulltext','semantic','hybrid'):
        omitted={'mode'}
        if mode!='hybrid':omitted|={'search_order','keyword_mode','candidate_scope','candidate_limit','keyword_weight','semantic_weight'}
        if mode=='semantic':omitted|={'keyword_query','keyword_logic','match_mode','expansions'}
        if mode in ('keyword','fulltext'):omitted|={'semantic_query','query_preprocess'}
        if mode in ('semantic','fulltext'):omitted|={'fields'}
        tools.append(('academic_'+mode+'_search','直接调用统一学术检索服务：'+mode+'；limit为目标总数，0不限，page_size为每批容量，后续用result_id/cursor。',{'type':'object','properties':{k:v for k,v in properties.items() if k not in omitted},'additionalProperties':False}))
    tools.append(('academic_get_context','按当前可见文献的片段读取分级连续上下文，不重跑检索',{'type':'object','properties':{'document_id':{'type':'string'},'chunk_id':{'type':'string'},'expected_version':{'type':'string'},'mode':{'enum':['summary','expanded','section']},'window':{'type':'integer','minimum':0,'maximum':20}},'required':['document_id','chunk_id'],'additionalProperties':False}))
    from .academic_read import READ_TOOLS
    return tools+READ_TOOLS


def mcp_call(s,cfg,name,args):
    from .academic_read import READ_TOOLS,mcp_call as read_call
    if name in {entry[0] for entry in READ_TOOLS}:return read_call(s,cfg,name,args)
    service=AcademicSearch(s,cfg['collection_ids'])
    if name=='academic_get_context':return service.context(args['document_id'],args['chunk_id'],args.get('mode','summary'),args.get('window',1),args.get('expected_version',''))
    mode=name.removeprefix('academic_').removesuffix('_search')
    request={**args,'mode':mode,'collection_id':args.get('collection_id') or (cfg['collection_ids'][0] if cfg['collection_ids'] else 'default')}
    # The existing operator cap controls transport only. Explicitly disclose it.
    cap=cfg.get('max_results',50);requested=request.get('page_size',50)
    if cap:request['page_size']=min(requested,cap)
    result=service.search(request,record_history=False)
    return {**result,'transport_limit':cap,'requested_page_size':requested,'transport_notice':'本机MCP单次最大返回数限制分页容量；目标总数未截断' if cap and requested>cap else None}
