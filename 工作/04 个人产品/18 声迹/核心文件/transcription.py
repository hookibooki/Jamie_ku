"""Deterministic script normalization, separate from acoustic recognition."""
from functools import lru_cache
from opencc import OpenCC
import re
from terminology import DEFAULT_PROFILE, context, annotate


@lru_cache(maxsize=1)
def converter():
    return OpenCC('t2s')


def simplified(text):
    # OpenCC maps Chinese characters/phrases; Latin words, digits and punctuation are retained.
    return converter().convert(text)


def options(language='zh', glossary='', profile=DEFAULT_PROFILE, tokenizer=None):
    prompt, hotwords = context(profile, glossary, tokenizer)
    # initial_prompt is applied only at the start when previous-text conditioning
    # is disabled. Keep domain context in the per-window hotwords prompt instead,
    # so a long meeting does not lose its business vocabulary after ~30 seconds.
    initial_prompt = prompt
    if profile != 'general':
        hotwords = ((hotwords or '') + ' ' + prompt).strip()
        initial_prompt = None
    return dict(task='transcribe', language=None if language in ('', 'mixed') else language,
                multilingual=language == 'mixed', vad_filter=True,
                vad_parameters=dict(min_silence_duration_ms=700, speech_pad_ms=400),
                beam_size=8 if profile != 'general' else 5, temperature=(0.0, 0.2, 0.4, 0.6, 0.8, 1.0),
                word_timestamps=True,
                condition_on_previous_text=False,
                initial_prompt=initial_prompt, hotwords=hotwords)


def transcript_rows(segments, profile=DEFAULT_PROFILE):
    """Use acoustic word alignment to retain sentence-level playback on Turbo models."""
    rows = []
    for segment in segments:
        words = getattr(segment, 'words', None)
        if not words:
            rows.append(dict(start=segment.start, end=segment.end, text=simplified(segment.text.strip()), speaker='', favorite=False))
            continue
        pending = []
        for word in words:
            pending.append(word)
            sentence_end = re.search(r'[。！？.!?][”’"\']*\s*$', word.word)
            if sentence_end or word.end - pending[0].start >= 15:
                rows.append(dict(start=pending[0].start, end=word.end,
                    text=simplified(''.join(w.word for w in pending).strip()), speaker='', favorite=False))
                pending = []
        if pending:
            rows.append(dict(start=pending[0].start, end=pending[-1].end,
                text=simplified(''.join(w.word for w in pending).strip()), speaker='', favorite=False))
    return [annotate(row, profile) for row in rows]
