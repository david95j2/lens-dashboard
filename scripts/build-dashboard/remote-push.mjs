// Only push the verified snapshot. No merge, force, or unrelated tags.
export async function capturePushTarget(repo, branch, git) {
  if (!branch || branch === 'HEAD') throw new Error('자동 푸시 차단: 작업 브랜치가 없습니다.');
  await git(repo, ['check-ref-format', 'refs/heads/'+branch]);
  const urls = (await git(repo, ['remote', 'get-url', '--push', '--all', 'origin'])).split(/\r?\n/).filter(Boolean);
  if (urls.length !== 1 || urls[0].startsWith('-')) throw new Error('자동 푸시 차단: origin 푸시 주소는 하나여야 합니다.');
  return {branch, remoteUrl:urls[0]};
}
export async function pushVerifiedJob(job, repo, git) {
  const target = job.pushTarget;
  if (!job.localCompleted || !target || !/^[a-f0-9]{40}$/.test(job.commit || ''))
    throw new Error('자동 푸시 차단: 검증된 완료 커밋 또는 원래 푸시 대상이 없습니다.');
  const current = await capturePushTarget(repo, target.branch, git);
  if (current.remoteUrl !== target.remoteUrl) throw new Error('자동 푸시 차단: origin 주소가 변경되었습니다.');
  const branchRef = 'refs/heads/'+target.branch;
  await git(repo, ['merge-base', '--is-ancestor', job.commit, branchRef]);
  const specs = [job.commit+':'+branchRef];
  const expected = new Map([[branchRef, job.commit]]);
  if (job.versionWorkflow || job.action === 'version') {
    if (job.versionTag !== 'v'+job.options?.version) throw new Error('자동 푸시 차단: 버전 태그가 일치하지 않습니다.');
    const ref = 'refs/tags/'+job.versionTag;
    await git(repo, ['check-ref-format', ref]);
    if (await git(repo, ['rev-parse', ref+'^{commit}']) !== job.commit)
      throw new Error('자동 푸시 차단: 태그의 기준 커밋이 변경되었습니다.');
    const object = await git(repo, ['rev-parse', ref]);
    specs.push(object+':'+ref); expected.set(ref, object);
  } else if (job.versionTag) throw new Error('자동 푸시 차단: 일반 커밋에 버전 태그를 전송할 수 없습니다.');
  await git(repo, ['-c', 'push.followTags=false', '-c', 'push.gpgSign=false', 'push', '--atomic', '--', target.remoteUrl, ...specs]);
  const output = await git(repo, ['ls-remote', '--refs', target.remoteUrl, ...expected.keys()]);
  const actual = new Map(output.split(/\r?\n/).filter(Boolean).map(line => { const [sha, ref] = line.split(/\s+/); return [ref,sha]; }));
  for (const [ref,sha] of expected) if (actual.get(ref) !== sha)
    throw new Error('원격 푸시 확인 실패: 원격 참조가 작업 결과와 다릅니다.');
  return [...expected.keys()];
}
