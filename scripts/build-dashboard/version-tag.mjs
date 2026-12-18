import {validVersion} from './workflow.mjs';

export function mergeVersionRecords(releases, jobs) {
  const records = new Map(releases.map(r => [`${r.product || 'lens'}:${r.version}`, r]));
  for (const job of jobs) {
    const r = job.releaseRecord;
    if (job.status !== 'succeeded' || !r || job.versionTag !== `v${r.version}`) continue;
    const key = `${r.product}:${r.version}`;
    if (!records.has(key)) records.set(key, r);
  }
  return [...records.values()];
}

export async function createVersionRecord(job, repo, git) {
  const date = new Date(await git(repo, ['show', '-s', '--format=%cI', job.commit]));
  if (!Number.isFinite(date.getTime())) throw new Error('버전 커밋의 날짜를 확인하지 못했습니다.');
  const subject = await git(repo, ['show', '-s', '--format=%s', job.commit]);
  return {product:job.product, version:job.options.version,
    date:new Intl.DateTimeFormat('en-CA',{timeZone:'Asia/Seoul',year:'numeric',month:'2-digit',day:'2-digit'}).format(date),
    summary:subject, note:'버전 업그레이드 및 로컬 Git 태그 생성. 실제 배포 완료를 의미하지 않습니다.',
    referenceCommit:job.commit, commitSubject:subject};
}

// Git writes belong to the dashboard, not the agent. Retries target the original commit.
export async function ensureVersionTag(job, repo, git) {
  if (job.action !== 'version' && !(job.action === 'sync' && job.versionWorkflow)) return null;
  const version = job.options?.version;
  if (!validVersion(version) || !/^[a-f0-9]{40}$/.test(job.commit || ''))
    throw new Error('버전 태그를 생성할 버전 또는 커밋이 올바르지 않습니다.');
  const readCommitted = file => git(repo, ['show', `${job.commit}:${file}`]);
  if (job.product === 'installer') {
    const config = await readCommitted('LensInstaller/SiriusApi.json');
    if (JSON.parse(config.replace(/^\uFEFF/, '')).installerVersion !== version)
      throw new Error('커밋의 인스톨러 설정 버전과 요청 버전이 다릅니다.');
    for (const project of ['LensInstaller', 'LensUnInstaller']) {
      const source = await readCommitted(`${project}/${project}.csproj`);
      const assemblyVersion = source.match(/<AssemblyVersion>([^<]+)<\/AssemblyVersion>/)?.[1];
      if (source.match(/<Version>([^<]+)<\/Version>/)?.[1] !== version ||
          source.match(/<FileVersion>([^<]+)<\/FileVersion>/)?.[1] !== `${version}.0` ||
          (assemblyVersion !== undefined && assemblyVersion !== `${version}.0`))
        throw new Error(`${project}의 버전과 요청 버전이 달라 태그를 생성하지 않았습니다.`);
    }
  } else {
    const source = await readCommitted('src/SiriusLens.App/SiriusLens.App.csproj');
    if (source.match(/<Version>([^<]+)<\/Version>/)?.[1] !== version)
      throw new Error('커밋의 버전과 요청 버전이 달라 태그를 생성하지 않았습니다.');
  }
  const tag = `v${version}`;
  if (await git(repo, ['tag', '--list', tag])) {
    if (await git(repo, ['rev-parse', `refs/tags/${tag}^{commit}`]) !== job.commit)
      throw new Error(`${tag} 태그가 다른 커밋에 있습니다. 기존 태그는 변경하지 않았습니다.`);
  } else {
    await git(repo, ['tag', '-a', tag, job.commit, '-m', `${job.product === 'lens' ? 'SIRIUS LENS' : 'LENS Installer'} ${tag}`]);
  }
  if (await git(repo, ['rev-parse', `refs/tags/${tag}^{commit}`]) !== job.commit)
    throw new Error(`${tag} 태그 확인에 실패했습니다.`);
  return tag;
}
