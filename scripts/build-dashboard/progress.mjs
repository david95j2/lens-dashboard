// Consume JSONL incrementally: stdout chunks need not align with event boundaries.
export function createProgressReader(job, clock = () => new Date().toISOString()) {
  let pending = '';
  const stages = ['변경 검토', '검증', '커밋', 'Notion 작성', '최종 확인'];
  const notionUrl = value => {
    try { const u = new URL(value); return u.protocol === 'https:' && /(^|\.)notion\.(so|com)$/.test(u.hostname); } catch { return false; }
  };
  return chunk => {
    if (!chunk) return;
    job.lastActivityAt = clock();
    pending += chunk;
    const lines = pending.split('\n'); pending = lines.pop();
    if (pending.length > 2000000) pending = '';
    for (const line of lines) {
      let event; try { event = JSON.parse(line); } catch { continue; }
      const item = event.item;
      if (!item) continue;
      if (item.type === 'mcp_tool_call') {
        if (event.type === 'item.started') { job.waitingItem = item.id; job.waitingFor = '외부 도구 응답 대기'; }
        else if (job.waitingItem === item.id) { delete job.waitingItem; delete job.waitingFor; }
      }
      if (event.type !== 'item.completed' || item.type !== 'agent_message') continue;
      let result; try { result = JSON.parse(item.text); } catch { continue; }
      if (typeof result.summary === 'string' && result.summary.trim()) {
        job.summary = result.summary.slice(0, 6000);
        const stage = stages.find(s => result.summary.startsWith(`[${s}]`));
        if (stage) job.progressStage = stage;
      }
      // Intermediate results are reported, not final verification or success.
      if (typeof result.commit === 'string' && /^[a-f0-9]{40}$/.test(result.commit)) job.reportedCommit = result.commit;
      for (const key of ['taskUrl', 'versionUrl']) if (notionUrl(result[key])) job[key] = result[key];
    }
  };
}
