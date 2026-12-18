import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp, mkdir, writeFile, rm} from 'node:fs/promises';
import path from 'node:path';
import {execFile} from 'node:child_process';
import {promisify} from 'node:util';
import {ensureVersionTag, createVersionRecord, mergeVersionRecords} from '../version-tag.mjs';
const exec = promisify(execFile);
const git = async (repo,args) => (await exec('git',args,{cwd:repo,windowsHide:true})).stdout.trim();

for (const product of ['lens','installer']) test(`${product}: annotated local tag, retry, conflict and record`, async () => {
  const base=path.resolve('artifacts/version-tag-tests'); await mkdir(base,{recursive:true});
  const repo=await mkdtemp(path.join(base,'repo-'));
  try {
    await git(repo,['init']);
    await git(repo,['config','user.name','Test']); await git(repo,['config','user.email','test@example.invalid']);
    await git(repo,['config','commit.gpgsign','false']); await git(repo,['config','tag.gpgsign','false']);
    const file=product==='lens'?'src/SiriusLens.App/SiriusLens.App.csproj':'LensInstaller/SiriusApi.json';
    await mkdir(path.dirname(path.join(repo,file)),{recursive:true});
    await writeFile(path.join(repo,file), product==='lens'?'<Project><Version>1.0.3</Version></Project>':JSON.stringify({installerVersion:'1.0.3'}));
    if (product === 'installer') {
      await mkdir(path.join(repo,'LensUnInstaller'));
      for (const name of ['LensInstaller','LensUnInstaller'])
        await writeFile(path.join(repo,name,`${name}.csproj`), '<Project><PropertyGroup><Version>1.0.3</Version><FileVersion>1.0.3.0</FileVersion></PropertyGroup></Project>');
    }
    await git(repo,['add','.']); await git(repo,['commit','-m','Version 1.0.3']);
    const commit=await git(repo,['rev-parse','HEAD']);
    const job={action:'version',product,options:{version:'1.0.3'},commit};
    assert.equal(await ensureVersionTag(job,repo,git),'v1.0.3');
    assert.equal(await git(repo,['cat-file','-t','v1.0.3']),'tag');
    const object=await git(repo,['rev-parse','v1.0.3']);
    await git(repo,['commit','--allow-empty','-m','Later commit']);
    assert.equal(await ensureVersionTag({...job,action:'sync',versionWorkflow:true},repo,git),'v1.0.3');
    assert.equal(await git(repo,['rev-parse','v1.0.3']),object);
    assert.equal(await git(repo,['rev-parse','v1.0.3^{commit}']),commit);
    await assert.rejects(ensureVersionTag({...job,commit:await git(repo,['rev-parse','HEAD'])},repo,git),/다른 커밋/);
    await assert.rejects(ensureVersionTag({...job,options:{version:'1.0.4'}},repo,git),/버전/);
    assert.equal(await git(repo,['tag','--list','v1.0.4']),'');
    const releaseRecord=await createVersionRecord(job,repo,git);
    assert.equal(releaseRecord.referenceCommit,commit);
    assert.equal(releaseRecord.summary,'Version 1.0.3');
    const success={...job,status:'succeeded',versionTag:'v1.0.3',releaseRecord};
    assert.deepEqual(mergeVersionRecords([], [success,success]),[releaseRecord]);
    assert.deepEqual(mergeVersionRecords([], [{...success,status:'partial'}]),[]);
    const edited={...releaseRecord,summary:'Manual title'};
    assert.deepEqual(mergeVersionRecords([edited],[success]),[edited]);
    assert.equal(await git(repo,['remote']), '');
    if (product === 'installer') {
      await writeFile(path.join(repo,'LensInstaller/SiriusApi.json'), JSON.stringify({installerVersion:'1.0.4'}));
      await writeFile(path.join(repo,'LensInstaller/LensInstaller.csproj'), '<Project><PropertyGroup><Version>1.0.4</Version><FileVersion>1.0.4.0</FileVersion></PropertyGroup></Project>');
      await git(repo,['add','.']);
      await git(repo,['commit','-m','Missed the uninstaller version']);
      const upgrade={...job,options:{version:'1.0.4'},commit:await git(repo,['rev-parse','HEAD'])};
      await assert.rejects(ensureVersionTag(upgrade,repo,git),/LensUnInstaller의 버전/);
      await assert.rejects(ensureVersionTag({...upgrade,action:'sync',versionWorkflow:true},repo,git),/LensUnInstaller의 버전/);
      assert.equal(await git(repo,['tag','--list','v1.0.4']),'');
    }
  } finally { await rm(repo,{recursive:true,force:true}); }
});

test('commit, build and ordinary Notion retries never write tags',async()=>{
  for(const action of ['commit','build','sync'])
    assert.equal(await ensureVersionTag({action},'unused',()=>{throw new Error('must not call git');}),null);
});
