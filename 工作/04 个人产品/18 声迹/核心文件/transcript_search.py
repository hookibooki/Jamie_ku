"""Exact, candidate-term and phonetic retrieval; search never changes the transcript."""
from functools import lru_cache
import re
from pypinyin import lazy_pinyin, Style
from transcription import simplified


@lru_cache(maxsize=8192)
def tokens(text):
    return tuple(lazy_pinyin(simplified(text).casefold(),style=Style.NORMAL,
        errors=lambda value:re.findall(r'[a-z0-9]+',value.casefold())))


def near_syllable(value):
    value=re.sub(r'^(zh|ch|sh)',lambda m:m.group()[0],value)
    return value[:-1] if value.endswith('ng') else value


def find(segments, query, near=True, only_checks=False):
    query=simplified(str(query).strip())
    if len(query)>80:
        raise ValueError('关键词最多 80 字')
    needle=query.casefold()
    qtokens=tokens(query) if near and query else ()
    hits=[]
    for index,s in enumerate(segments):
        if only_checks and not s.get('term_checks'):
            continue
        text=s['text'];kind=matched=None
        if not query:
            if only_checks:
                kind,matched='待核对',text
            else:
                continue
        elif needle in simplified(text).casefold() or needle in str(s.get('speaker','')).casefold():
            kind,matched='精确',query
        elif near:
            for check in s.get('term_checks',[]):
                if needle in simplified(check['suggestion']).casefold():
                    kind,matched='术语候选',check['heard'];break
            if not kind and needle in simplified(s.get('asr_text','')).casefold():
                kind,matched='原识别',query
            if not kind and len(qtokens)>=2:
                values=tokens(text)
                for pos in range(len(values)-len(qtokens)+1):
                    window=values[pos:pos+len(qtokens)]
                    if window==qtokens:
                        kind,matched='同音',text;break
                    if tuple(map(near_syllable,window))==tuple(map(near_syllable,qtokens)):
                        kind,matched='近音',text;break
        if kind:
            hits.append({'index':index,'start':s['start'],'end':s['end'],'kind':kind,'matched':matched,'text':text[:500]})
    return {'hits':hits[:1000],'total':len(hits),'query':query,'limited':len(hits)>1000}
