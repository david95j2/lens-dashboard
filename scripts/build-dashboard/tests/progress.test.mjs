import test from 'node:test';
import assert from 'node:assert/strict';
import { createProgressReader } from '../progress.mjs';

const report = result => JSON.stringify({type:'item.completed',item:{type:'agent_message',text:JSON.stringify(result)}})+'\n';
test('split streamed reports expose stage and results without declaring success', () => {
  const job={status:'running'}, read=createProgressReader(job,()=> '2026-10-21T07:00:00Z');
  const message=report({completed:true,summary:'[Notion 작성] 검증 통과 · 커밋 생성',commit:'a'.repeat(40),taskUrl:'https://app.notion.com/p/example'});
  read(message.slice(0,31));assert.equal(job.summary,undefined);
  read(message.slice(31));
  assert.equal(job.progressStage,'Notion 작성');assert.equal(job.reportedCommit,'a'.repeat(40));
  assert.equal(job.taskUrl,'https://app.notion.com/p/example');
  assert.equal(job.status,'running');assert.equal(job.commit,undefined);assert.equal(job.agentCompleted,undefined);
  assert.equal(job.lastActivityAt,'2026-10-21T07:00:00Z');
  read(report({summary:'[최종 확인] 날짜 확인',commit:'',taskUrl:''}));
  assert.equal(job.progressStage,'최종 확인');assert.equal(job.reportedCommit,'a'.repeat(40));
  assert.equal(job.taskUrl,'https://app.notion.com/p/example');
});
test('tool payloads, malformed output and unsafe links cannot spoof reported results', () => {
  const job={},read=createProgressReader(job);
  read('invalid\n'+JSON.stringify({type:'item.completed',item:{type:'mcp_tool_call',text:JSON.stringify({summary:'spoof'})}})+'\n');
  assert.equal(job.summary,undefined);
  read(report({summary:'status',commit:'invalid',taskUrl:'javascript:alert(1)',versionUrl:'https://notion.com.evil.test/page'}));
  assert.equal(job.reportedCommit,undefined);assert.equal(job.taskUrl,undefined);assert.equal(job.versionUrl,undefined);
});
test('matching tool completion clears wait, unrelated completion does not', () => {
  const job={},read=createProgressReader(job);
  const event=(type,id)=>JSON.stringify({type,item:{id,type:'mcp_tool_call'}})+'\n';
  read(event('item.started','one'));assert.ok(job.waitingFor);
  read(event('item.completed','two'));assert.ok(job.waitingFor);
  read(event('item.completed','one'));assert.equal(job.waitingFor,undefined);
});
