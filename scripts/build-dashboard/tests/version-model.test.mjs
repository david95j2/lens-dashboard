import test from 'node:test';
import assert from 'node:assert/strict';
import {resolveAgentSettings} from '../workflow.mjs';

test('version workflow overrides model and effort for both products',()=>{
  for(const product of ['lens','installer'])
    assert.deepEqual(resolveAgentSettings({action:'version',product,model:'gpt-5.6-luna',effort:'high'}),
      {model:'gpt-6-astra',effort:'medium',versionWorkflow:true});
});
test('version retries stay fixed across repeated retries',()=>{
  for(const original of [{action:'version'},{action:'sync',versionWorkflow:true}])
    assert.equal(resolveAgentSettings({action:'sync',model:'other',effort:'low'},original).model,'gpt-6-astra');
});
test('commit and regular retries preserve selected settings',()=>{
  assert.deepEqual(resolveAgentSettings({action:'commit',model:'gpt-5.6-luna',effort:'high'}),
    {model:'gpt-5.6-luna',effort:'high'});
  assert.deepEqual(resolveAgentSettings({action:'sync'},{action:'commit',model:'custom',effort:'low'}),
    {model:'custom',effort:'low'});
});
