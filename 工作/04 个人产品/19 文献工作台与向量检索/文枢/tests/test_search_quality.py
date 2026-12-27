"""Full-text provenance, evaluation units and safe local-only compatibility."""
import pytest
from app.main import app
from test_system import client,wait_task


@pytest.fixture
def hash_library(client):
    cfg=client.get('/api/settings').json()
    cfg['profile']={'provider':'hash','model':'local-hash-v1','dimension':8,'base_url':''}
    assert client.put('/api/settings',json=cfg).status_code==200
    return client.post('/api/collections',json={'name':'检索验收临时库'}).json()['id']


def import_text(client,collection_id,text):
    response=client.post('/api/import',params={'collection_id':collection_id},files={'files':('quality.md',text.encode())})
    assert response.status_code==200,response.text
    task=wait_task(client,response.json()[0]['id'])
    assert task['status']=='completed',task
    return client.get('/api/documents/'+task['document_id']).json()


def test_fulltext_terms_across_windows_return_exact_bounded_provenance(client,hash_library):
    client.put('/api/collections/'+hash_library+'/settings',json={'chunk_config':{'max_chars':12000,'overlap_sentences':0}})
    text='起首标记。'+('甲'*64000)+'跨窗关键词'+('乙'*2500)+'末端标记。'
    document=import_text(client,hash_library,text)
    response=client.post('/api/search',json={'query':'起首标记 跨窗关键词 末端标记','mode':'fulltext','collection_id':hash_library})
    assert response.status_code==200,response.text
    result=response.json()['results'][0]
    assert result['document_id']==document['id']
    assert text[result['char_start']:result['char_end']]==result['text_original']
    assert len(result['text_original'])<1000
    assert len(result['matched_ranges'])==3
    for hit in result['matched_ranges']:
        assert text[hit['char_start']:hit['char_end']]==hit['term']
    assert client.post('/api/search',json={'query':'不存在','mode':'fulltext','collection_id':hash_library}).json()['returned']==0


def test_extended_filters_and_metadata_exports_preserve_text(client,hash_library):
    document=import_text(client,hash_library,'盐业与地方社会；可核查的原文。')
    metadata={'title':'=公式应作为文本','publication_date':'2026','tags':['盐业'],'institutions':['书院'],'favorite':True,'custom_fields':{'馆藏号':'A-1'}}
    assert client.patch('/api/documents/'+document['id']+'/metadata',json=metadata).status_code==200
    assert len(client.get('/api/documents',params={'collection_id':hash_library,'tags':'盐业','favorite':'true'}).json())==1
    query={'query':'地方社会','mode':'keyword','collection_id':hash_library,'filters':{'publication_date':'2026','institutions':'书院','tags':'盐业'}}
    assert client.post('/api/search',json=query).json()['returned']==1
    query['filters']['tags']='其他'
    assert client.post('/api/search',json=query).json()['returned']==0
    client.post('/api/search',json={'query':'地方社会','mode':'fulltext','collection_id':hash_library})
    assert client.get('/api/history').json()[0]['collection_id']==hash_library
    exported=client.get('/api/documents/export',params={'format':'csv','collection_id':hash_library})
    assert exported.status_code==200 and "'=公式应作为文本" in exported.text
    assert client.get('/api/documents/'+document['id']).json()['text']==document['text']


def test_metadata_topic_links_affect_scope_and_evidence_unlink_keeps_snapshot(client,hash_library):
    document=import_text(client,hash_library,'文献关联到专题，不改写正文。')
    topic=client.post('/api/topics',json={'name':'指定资料范围','collection_ids':['default']}).json()
    assert client.get('/api/topics/'+topic['id']).json()['document_count']==0
    linked=client.patch('/api/documents/'+document['id']+'/metadata',json={'topic_ids':[topic['id']]})
    assert linked.status_code==200
    assert client.get('/api/topics/'+topic['id']).json()['document_count']==1
    assert client.patch('/api/documents/'+document['id']+'/metadata',json={'topic_ids':['missing']}).status_code==400
    note=client.post('/api/notes',json={'document_id':document['id'],'chunk_id':document['chunks'][0]['id']}).json()
    client.post('/api/topics/'+topic['id']+'/evidence',json={'note_ids':[note['id']]})
    assert len(client.get('/api/topics/'+topic['id']+'/evidence').json())==1
    removed=client.post('/api/topics/'+topic['id']+'/evidence/remove',json={'note_ids':[note['id']]})
    assert removed.status_code==200 and removed.json()['removed']==1
    assert client.get('/api/topics/'+topic['id']+'/evidence').json()==[]
    assert any(n['id']==note['id'] for n in client.get('/api/notes').json())


def test_evaluation_deduplicates_documents_and_reruns_existing_suite(client,hash_library):
    client.put('/api/collections/'+hash_library+'/settings',json={'chunk_config':{'max_chars':100,'overlap_sentences':0}})
    document=import_text(client,hash_library,'# 盐业材料\n\n'+('盐业与地方社会的论证，需要核对原始材料。\n\n'*30))
    response=client.post('/api/evaluations',json={'name':'文献口径','collection_ids':[hash_library],'modes':['keyword'],
          'cases':[{'query':'盐业','relevant_document_ids':[document['id']]}]})
    assert response.status_code==200,response.text
    value=response.json();task=wait_task(client,value['task']['id'])
    assert task['status']=='completed',task
    result=task['result']['results'][0]
    assert result['document_ids']==[document['id']]
    assert result['precision_at_10']==1 and result['recall_at_10']==1
    assert result['config_version']
    repeated=client.post('/api/evaluations/'+value['suite']['id']+'/run')
    assert repeated.status_code==200
    assert wait_task(client,repeated.json()['id'])['status']=='completed'
    assert len(client.get('/api/evaluations').json()['suites'])==1
    invalid=client.post('/api/evaluations',json={'cases':[{'query':'x','relevant_document_ids':[[]]}]})
    assert invalid.status_code==400


def test_legacy_external_job_requires_new_scope_and_writing_stays_local(client,hash_library,monkeypatch):
    document=import_text(client,hash_library,'# 写作示例\n\n## 摘要\n\n盐业的研究方法。')
    client.patch('/api/documents/'+document['id']+'/metadata',json={'folder':'tutor'})
    monkeypatch.setenv('TUTOR_BASE_URL','https://must-not-be-called.invalid/v1')
    monkeypatch.setenv('TUTOR_MODEL','legacy-model')
    monkeypatch.setenv('TUTOR_API_KEY','synthetic-unused-key')
    writing=client.post('/api/tutor/distill')
    assert writing.status_code==410 and '独立' in writing.json()['detail']
    assert client.get('/api/writing/documents').json()['total']==0
    topic=client.post('/api/topics',json={'name':'旧任务','collection_ids':[hash_library]}).json()
    unsafe=app.state.store.queue_job('topic_analysis',{'topic_id':topic['id'],'allow_external':True})
    failed=wait_task(client,unsafe['id'])
    assert failed['status']=='failed' and '快照' in failed['error']
