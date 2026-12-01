import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,mkdir,rm,readFile} from 'node:fs/promises';
import path from 'node:path';
import {saveVersionDescription,versionRecordNotice} from '../version-description.mjs';
import {createRecordEdits} from '../record-edits.mjs';
import {makePrompt} from '../workflow.mjs';
const job={action:'version',product:'lens',options:{version:'1.0.9'},agentCompleted:true,releaseTitle:'균열 측정 오류 수정',releaseDescription:'픽셀 크기 변경 시 측정값 유지\n보고서 출력 오류 수정'};

test('persists readable title and description, survives restart and preserves manual edits',async()=>{
 const base=path.resolve('artifacts/version-description-tests');await mkdir(base,{recursive:true});
 const root=await mkdtemp(path.join(base,'case-'));
 try {
  const store=createRecordEdits(root);
  assert.equal(await saveVersionDescription(job,store),true);
  const reopened=createRecordEdits(root);
  const id='release:lens:1.0.9';
  assert.deepEqual((await reopened.read())[id],{title:job.releaseTitle,content:job.releaseDescription+'\n\n'+versionRecordNotice});
  await reopened.save({id,title:'사람이 수정한 제목',content:'사람이 수정한 설명'},[id]);
  assert.equal(await saveVersionDescription({...job,action:'sync',versionWorkflow:true,releaseTitle:'다시 생성'},reopened),false);
  assert.equal((await reopened.read())[id].title,'사람이 수정한 제목');
  assert.equal((await reopened.read())[id].content,'사람이 수정한 설명');
  assert.equal(await saveVersionDescription({...job,product:'installer'},reopened),true);
  assert.equal(Object.keys(await reopened.read()).length,2);
 } finally {await rm(root,{recursive:true,force:true});}
});

test('version retry uses original version and ordinary actions never touch records',async()=>{
 let saved;
 const store={read:async()=>saved?{[saved.id]:saved}:{},save:async body=>{saved=body;}};
 assert.equal(await saveVersionDescription({...job,action:'sync',versionWorkflow:true,currentVersion:'2.0.0'},store),true);
 assert.equal(saved.id,'release:lens:1.0.9');
 for(const action of ['commit','build','sync']) assert.equal(await saveVersionDescription({...job,action}, {read(){throw Error('must not read');}}),false);
});

test('missing, generic and overlong descriptions fail without saving',async()=>{
 const store={read:async()=>({}),save:async()=>{throw Error('must not save');}};
 for(const change of [{agentCompleted:false},{releaseTitle:''},{releaseDescription:''},{releaseTitle:'x'.repeat(201)},{releaseTitle:'a\nb'}, {releaseDescription:'x'.repeat(2801)},{releaseTitle:'SIRIUS LENS 1.0.9 버전 및 다국어 변경 이력 반영'}, {options:{version:'bad'}}])
  await assert.rejects(saveVersionDescription({...job,...change},store));
});

test('save failure and failed readback are surfaced',async()=>{
 await assert.rejects(saveVersionDescription(job,{read:async()=>({}),save:async()=>{throw Error('disk unavailable');}}),/disk unavailable/);
 await assert.rejects(saveVersionDescription(job,{read:async()=>({}),save:async()=>{}}),/저장 결과/);
});

test('worker prompt and output schema require separate user-facing release fields',async()=>{
 const schema=JSON.parse(await readFile(new URL('../agent-result.schema.json',import.meta.url),'utf8'));
 for(const key of ['releaseTitle','releaseDescription']) {assert.ok(schema.required.includes(key));assert.equal(schema.properties[key].type,'string');}
 const prompt=makePrompt({...job,id:'test'},{notion:{}},'repo');
 for(const text of ['DASHBOARD VERSION DESCRIPTION','original version commit','Installer use its own','releaseTitle','releaseDescription','do not claim deployment']) assert.ok(prompt.includes(text),text);
});
