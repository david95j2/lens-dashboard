import test from 'node:test';
import assert from 'node:assert/strict';
import {notionPageUrl, hasWorkFolder} from '../public/history.js';

test('repairs saved app Notion page links without losing query or fragment', () => {
  const id='3fe878ca58a980909294d84b715ec5f4';
  assert.equal(notionPageUrl(`https://app.notion.com/${id}?pvs=204#details`), `https://app.notion.com/p/${id}?pvs=204#details`);
  assert.equal(notionPageUrl(`https://app.notion.com/p/${id}`), `https://app.notion.com/p/${id}`);
  assert.equal(notionPageUrl(`https://www.notion.so/${id}`), `https://www.notion.so/${id}`);
  for(const value of ['javascript:alert(1)', 'https://notion.com.evil.test/page', null, 'https://user@notion.com/page'])
    assert.equal(notionPageUrl(value), null);
});
test('commit jobs never offer work folders, including completed and failed jobs', () => {
  for(const status of ['running','succeeded','failed','partial'])
    assert.equal(hasWorkFolder({action:'commit',status}),false);
  assert.equal(hasWorkFolder({action:'build'}),true);
  assert.equal(hasWorkFolder({action:'version'}),true);
});
