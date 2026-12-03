import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,mkdir,writeFile,rename} from 'node:fs/promises';
import path from 'node:path';
import {execFile} from 'node:child_process';
import {promisify} from 'node:util';
import {once} from 'node:events';
import {capturePushTarget,pushVerifiedJob} from '../remote-push.mjs';
import {createDashboard} from '../server.mjs';
const exec=promisify(execFile);
const git=async(cwd,args)=>(await exec('git',args,{cwd,windowsHide:true})).stdout.trim();
async function fixture(){
 const base=path.resolve('artifacts/remote-push-tests');await mkdir(base,{recursive:true});
 const dir=await mkdtemp(path.join(base,'case-')),repo=path.join(dir,'repo'),remote=path.join(dir,'origin.git');
 await mkdir(repo);await git(dir,['init','--bare',remote]);await git(repo,['init','-b','main']);
 await git(repo,['config','user.name','Test']);await git(repo,['config','user.email','test@example.invalid']);
 await git(repo,['config','commit.gpgsign','false']);await git(repo,['config','tag.gpgsign','false']);
 const file=path.join(repo,'src/SiriusLens.App/SiriusLens.App.csproj');await mkdir(path.dirname(file),{recursive:true});
 await writeFile(file,'<Project><Version>1.0.8</Version></Project>');await git(repo,['add','.']);await git(repo,['commit','-m','Initial']);
 const main=await git(repo,['rev-parse','HEAD']);await git(repo,['remote','add','origin',remote]);await git(repo,['push','origin','main']);
 await git(repo,['switch','-c','feature/test']);
 return {dir,repo,remote,file,main};
}
async function commit(f,name='Change') {await writeFile(path.join(f.repo,'change.txt'),name);await git(f.repo,['add','.']);await git(f.repo,['commit','-m',name]);return git(f.repo,['rev-parse','HEAD']);}
const refs=remote=>git(remote,['for-each-ref','--format=%(refname) %(objectname)']);
test('ordinary push includes only saved branch commit, despite followTags and later HEAD',async()=>{
 const f=await fixture(),sha=await commit(f);await git(f.repo,['tag','-a','v9.0.0','-m','Unrelated']);
 await git(f.repo,['config','push.followTags','true']);await commit(f,'Later');
 const job={action:'commit',localCompleted:true,commit:sha,pushTarget:await capturePushTarget(f.repo,'feature/test',git)};
 await pushVerifiedJob(job,f.repo,git);
 assert.equal(await git(f.remote,['rev-parse','refs/heads/feature/test']),sha);
 assert.equal(await git(f.remote,['rev-parse','refs/heads/main']),f.main);assert.doesNotMatch(await refs(f.remote),/refs\/tags/);
 await pushVerifiedJob(job,f.repo,git);
});
test('version atomic push rejects conflicting tag without moving branch',async()=>{
 const f=await fixture(),sha=await commit(f);
 await git(f.remote,['tag','v1.0.9',f.main]);await git(f.repo,['tag','-a','v1.0.9','-m','Release']);
 const job={action:'version',versionWorkflow:true,localCompleted:true,commit:sha,options:{version:'1.0.9'},versionTag:'v1.0.9',pushTarget:await capturePushTarget(f.repo,'feature/test',git)};
 await assert.rejects(pushVerifiedJob(job,f.repo,git));assert.doesNotMatch(await refs(f.remote),/refs\/heads\/feature\/test/);
 assert.equal(await git(f.remote,['rev-parse','v1.0.9']),f.main);
});
test('divergent remote branch is not overwritten',async()=>{
 const f=await fixture(),sha=await commit(f);await git(f.repo,['push','origin','feature/test']);
 const later=await commit(f,'Remote newer');await git(f.repo,['push','origin','feature/test']);
 await assert.rejects(pushVerifiedJob({action:'commit',localCompleted:true,commit:sha,pushTarget:await capturePushTarget(f.repo,'feature/test',git)},f.repo,git));
 assert.equal(await git(f.remote,['rev-parse','refs/heads/feature/test']),later);
});
test('missing snapshot, remote change, mismatched tag and detached branch are blocked',async()=>{
 const f=await fixture(),sha=await commit(f);const target=await capturePushTarget(f.repo,'feature/test',git);
 await assert.rejects(capturePushTarget(f.repo,'',git),/차단/);
 await assert.rejects(pushVerifiedJob({localCompleted:true,commit:sha},f.repo,git),/차단/);
 const job={localCompleted:true,commit:sha,pushTarget:target,action:'version',versionWorkflow:true,options:{version:'1.0.9'},versionTag:'v1.0.9'};
 await git(f.repo,['tag','v1.0.9',f.main]);await assert.rejects(pushVerifiedJob(job,f.repo,git),/기준 커밋/);
 await git(f.repo,['remote','set-url','origin',f.remote+'-different']);await assert.rejects(pushVerifiedJob(job,f.repo,git),/주소/);
 assert.equal(await git(f.remote,['rev-parse','refs/heads/main']),f.main);
});
for(const action of ['commit','version'])test(action+': API persists local success and restart retries push without agent or Notion',async()=>{
 const f=await fixture(),dataRoot=path.join(f.dir,'jobs');let calls=0;
 if(action==='commit')await writeFile(path.join(f.repo,'pending.txt'),'pending');
 const config={lensPath:f.repo,installerPath:f.repo,codexCommand:'fake-codex',notion:{productName:'SIRIUS LENS'}};
 const execute=async(command,args)=>{
  calls++;if(action==='version')await writeFile(f.file,'<Project><Version>1.0.9</Version></Project>');
  const sha=await commit(f);await writeFile(args[args.indexOf('-o')+1],JSON.stringify({completed:true,commit:sha,summary:'완료',taskUrl:'https://notion.so/task',versionUrl:'https://notion.so/version',releaseTitle:'사진 처리 개선',releaseDescription:'사진 처리 개선 반영'}));
  await rename(f.remote,f.remote+'.offline');
 };
 let d=await createDashboard({config,dataRoot,execute});
 async function open(){d.server.listen(0,'127.0.0.1');await once(d.server,'listening');const url='http://127.0.0.1:'+d.server.address().port;const state=await(await fetch(url+'/api/state')).json();return body=>fetch(url+'/api/jobs',{method:'POST',headers:{'Content-Type':'application/json','X-Dashboard-Token':state.token},body:JSON.stringify(body)});}
 async function wait(){for(let i=0;i<400&&d.jobs[0].status==='running';i++)await new Promise(r=>setTimeout(r,25));assert.notEqual(d.jobs[0].status,'running');}
 let post=await open();let original;
 try{
  const response=await post({product:'lens',action,version:action==='version'?'1.0.9':''});assert.equal(response.status,202,await response.text());await wait();
  original=d.jobs[0];assert.equal(original.localCompleted,true);assert.equal(original.pushStatus,'failed');assert.equal(original.status,'partial');
 }finally{d.server.close();await once(d.server,'close');}
 await rename(f.remote+'.offline',f.remote);
 await commit(f,'Later unrequested commit');
 d=await createDashboard({config,dataRoot,execute:async()=>{throw Error('agent must not run');}});post=await open();
 try{
  const response=await post({product:'lens',action:'sync',jobId:original.id});assert.equal(response.status,202,await response.text());await wait();
  const result=d.jobs[0];assert.equal(result.status,'succeeded',result.summary);assert.equal(result.pushStatus,'succeeded');assert.equal(calls,1);
  assert.equal(await git(f.remote,['rev-parse','refs/heads/feature/test']),original.commit);assert.equal(await git(f.remote,['rev-parse','refs/heads/main']),f.main);
  if(action==='version')assert.equal(await git(f.remote,['rev-parse','v1.0.9^{commit}']),original.commit);
  else assert.doesNotMatch(await refs(f.remote),/refs\/tags/);
  assert.equal(result.taskUrl,original.taskUrl);
 }finally{d.server.close();await once(d.server,'close');}
});
