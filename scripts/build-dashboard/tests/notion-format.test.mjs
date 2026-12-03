import test from 'node:test';
import assert from 'node:assert/strict';
import { makePrompt } from '../workflow.mjs';

for (const [product, action, versionWorkflow, expected] of [
  ['lens', 'version', false, true],
  ['lens', 'sync', true, true],
  ['lens', 'commit', false, false],
  ['lens', 'sync', false, false],
  ['installer', 'version', true, false],
  ['installer', 'sync', true, false],
]) {
  test(`${product} ${action} versionWorkflow=${versionWorkflow} scopes version metadata safely`, () => {
    const prompt = makePrompt({id:'metadata-job', product, action, versionWorkflow,
      currentVersion:'1.0.3', options:{version:'1.0.4'}}, {notion:{productName:'SIRIUS LENS'}}, 'test-repo');
    assert.equal(prompt.includes('Required LENS version-page metadata'), expected);
    assert.ok(prompt.includes('Do not set 배포 일자 or 🚀 릴리즈'));
    if (expected) {
      for (const requirement of ['VERSION PAGE 담당자', 'preserving existing assignees',
        'numeric 1 (100%', 'never 100', 'Do not mark 100% while', 'icons/verified_blue',
        'name=verified and color=blue', 'Missing or mismatched metadata means completed=false',
        'including any existing 배포 일자']) assert.ok(prompt.includes(requirement), requirement);
    }
    if (product === 'installer') assert.ok(prompt.includes('Never create an Installer version record'));
  });
}

for (const product of ['lens', 'installer']) {
  for (const action of ['commit', 'version', 'sync']) {
    test(`${product} ${action} uses the shared evidence-based Notion format`, () => {
      const prompt = makePrompt({id:'new-job', originJob:'original-job', product, action,
        existingCommit:'a'.repeat(40), startedAt:'2026-10-21T00:00:00Z',
        currentVersion:'1.0.2', options:{version:'1.0.3'}},
      {notion:{productName:'SIRIUS LENS'}}, 'test-repo');
      const headings = ['1. 요약:', '2. 배경 및 문제점:', '3. 변경 사항:', '4. 검증 결과:', '5. 참고 정보:'];
      let previous = -1;
      for (const heading of headings) {
        const index = prompt.indexOf(heading);
        assert.ok(index > previous, `${heading} must exist in order`);
        previous = index;
      }
      assert.ok(prompt.includes("'배경 미확인'"));
      assert.ok(prompt.includes("'미실행'"));
      assert.ok(prompt.includes("'미확인'"));
      assert.ok(prompt.includes('Never claim a build, test count, manual UI check or success without evidence'));
      assert.ok(prompt.includes('concise Korean noun phrases'));
      assert.ok(prompt.includes('do not repeat them in the body'));
      assert.ok(prompt.includes('do not append duplicate generated sections on retries'));
      assert.ok(prompt.includes('Dashboard job: original-job'));
      assert.ok(prompt.includes('task-body heading order, recovery markers'));
    });
  }
}
