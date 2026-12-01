export const versionDescriptionPrompt = `DASHBOARD VERSION DESCRIPTION:
Always return releaseTitle and releaseDescription in the required JSON. For intermediate reports and non-version jobs use empty strings. For a successfully completed version upgrade, or a Notion-only retry of that version upgrade, provide both fields in Korean.
Derive them ONLY from the verified commits included in that version and that exact version's release notes. On retry read the original version commit, not later HEAD or unreleased changes. For Installer use its own verified changes; never copy LENS release notes.
releaseTitle: a concise user-facing headline of the main improvements, at most 200 characters. Do not use the version-bump commit subject, generic wording such as '버전 및 다국어 변경 이력 반영', or a workflow completion message.
releaseDescription: 3-6 short lines summarizing distinct user-visible changes; fewer lines are acceptable for a small hotfix. At most 2800 characters. Emphasize the main bug fix, omit source paths, commit/tag/Notion process details, and do not claim deployment. Do not invent changes. The dashboard adds the non-deployment notice itself. Keep summary as the separate job progress/result field.`;

export const versionRecordNotice = '버전 업그레이드 및 로컬 Git 태그 생성 기록이며, 실제 배포 완료를 의미하지 않습니다.';

export async function saveVersionDescription(job, store) {
  if (job.action !== 'version' && !(job.action === 'sync' && job.versionWorkflow)) return false;
  if (job.agentCompleted !== true) throw new Error('버전 작업 완료를 확인한 뒤 제목·설명을 저장할 수 있습니다.');
  const version=job.options?.version;
  if (!['lens','installer'].includes(job.product) || typeof version !== 'string' || !/^\d+\.\d+\.\d+$/.test(version))
    throw new Error('설명에 연결할 제품·버전을 확인할 수 없습니다.');
  const id=`release:${job.product}:${version}`;
  // A manual edit (including an earlier successful retry) takes precedence.
  if (Object.hasOwn(await store.read(), id)) return false;
  const title=typeof job.releaseTitle === 'string' ? job.releaseTitle.trim() : '';
  const description=typeof job.releaseDescription === 'string' ? job.releaseDescription.trim() : '';
  if (!title || title.length > 200 || /[\r\n]/.test(title) || /버전 및 다국어 변경 이력 반영/.test(title) || !description || description.length > 2800)
    throw new Error('버전 대표 제목·변경 설명이 누락되었거나 올바르지 않습니다. 기존 커밋을 유지한 채 재시도하세요.');
  await store.save({id,title,content:`${description}\n\n${versionRecordNotice}`},[id]);
  const saved=(await store.read())[id];
  if (saved?.title !== title || saved?.content !== `${description}\n\n${versionRecordNotice}`)
    throw new Error('버전 제목·설명 저장 결과를 확인하지 못했습니다. 재시도하세요.');
  return true;
}
