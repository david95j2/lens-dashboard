import test from 'node:test';
import assert from 'node:assert/strict';
import {nextPatchVersion,resolveVersionPlan,makePrompt} from '../workflow.mjs';
test('commit retains current LENS development version for both products',()=>{
 for(const product of ['lens','installer']) {
  const p=resolveVersionPlan({product,action:'commit'},null,'1.0.4');
  assert.equal(p.notionVersion,'1.0.4');assert.equal(p.nextBetaVersion,undefined);
 }
});
test('LENS upgrade selects development version without preparing another beta',()=>{
 for(const version of ['1.0.5','1.1.0']) {
  const p=resolveVersionPlan({product:'lens',action:'version',version},null,'1.0.4');
  assert.equal(p.notionVersion,version);assert.equal(p.nextBetaVersion,undefined);
  assert.equal(p.pendingBetaVersion,'1.0.4');assert.equal(p.previousNotionVersion,'1.0.4');
 }
 const installer=resolveVersionPlan({product:'installer',action:'version',version:'2.0.0'},null,'1.0.4');
 assert.equal(installer.notionVersion,'1.0.4');assert.equal(installer.nextBetaVersion,undefined);
});
test('retry retains snapshots even after source version advances; legacy is preserved',()=>{
 const plan=resolveVersionPlan({product:'lens',action:'version',version:'1.0.5'},null,'1.0.4');
 assert.deepEqual(resolveVersionPlan({action:'sync'},plan,'1.0.8'),plan);
 const legacy=resolveVersionPlan({action:'sync'},{notionVersion:'1.0.4'},'1.0.8');
 assert.equal(legacy.notionVersion,'1.0.4');assert.equal(legacy.versionPolicy,undefined);
 assert.throws(()=>nextPatchVersion('unknown'));
 assert.equal(nextPatchVersion('1.0.999'),'1.0.1000');
});
test('new prompt preserves development lifecycle without creating another beta',()=>{
 const plan=resolveVersionPlan({product:'lens',action:'version',version:'1.0.5'},null,'1.0.4');
 const prompt=makePrompt({...plan,product:'lens',action:'version',options:{version:'1.0.5'}},{notion:{}},'repo');
 for(const value of ['verified_yellow','Never calculate or create a next beta','nextBetaUrl','stop on duplicate']) assert.ok(prompt.includes(value),value);
});

test('ordinary commit never receives version upgrade instructions',()=>{
 const prompt=makePrompt({product:'lens',action:'commit',currentVersion:'1.0.9',notionVersion:'1.0.10',options:{}},{notion:{}},'repo');
 assert.ok(prompt.includes('Preserve source version 1.0.9'));
 assert.ok(!prompt.includes('For version: require clean initial worktree'));
 assert.ok(!prompt.includes('Set version to'));
});
test('1.0.9 stays fixed across commits; explicit upgrade alone advances target',()=>{
 for(const product of ['lens','installer']) {
  for(let i=0;i<3;i++) assert.equal(resolveVersionPlan({product,action:'commit'},null,'1.0.9').notionVersion,'1.0.9');
 }
 const upgrade=resolveVersionPlan({product:'lens',action:'version',version:'1.0.10'},null,'1.0.9');
 assert.equal(upgrade.notionVersion,'1.0.10');
 assert.equal(upgrade.nextBetaVersion,undefined);
 assert.equal(resolveVersionPlan({product:'lens',action:'commit'},null,'1.0.10').notionVersion,'1.0.10');
 assert.equal(resolveVersionPlan({action:'sync'},{notionVersion:'1.0.9',versionPolicy:3},'1.0.10').notionVersion,'1.0.9');
});
test('legacy retry keeps original lifecycle',()=>{
 const legacy={notionVersion:'1.0.10',versionPolicy:2,nextBetaVersion:'1.0.11'};
 const plan=resolveVersionPlan({action:'sync'},legacy,'1.0.9');
 assert.equal(plan.versionPolicy,2);
 assert.equal(plan.nextBetaVersion,'1.0.11');
});
test('confirmed version separates source and supports user selected minor upgrade',()=>{
 for(const source of ['1.0.8','1.0.9','1.0.11']) {
  assert.equal(resolveVersionPlan({product:'lens',action:'commit'},null,source,'1.0.8').notionVersion,'1.0.9');
 }
 for(const version of ['1.0.9','1.1.0']) {
  const plan=resolveVersionPlan({product:'lens',action:'version',version},null,'1.0.9','1.0.8');
  assert.equal(plan.notionVersion,version);
  assert.equal(plan.pendingBetaVersion,'1.0.9');
  assert.equal(plan.nextBetaVersion,nextPatchVersion(version));
  assert.equal(resolveVersionPlan({product:'lens',action:'commit'},null,version,version).notionVersion,nextPatchVersion(version));
  const prompt=makePrompt({...plan,product:'lens',action:'version',options:{version}},{notion:{}},'repo');
  assert.ok(prompt.includes('move ONLY their pending-beta relation to the target'));
 }
});