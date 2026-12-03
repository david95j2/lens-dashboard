import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import vm from 'node:vm';

test('UI clock advances without state changes and distinguishes missing telemetry from silence',()=>{
 const source=readFileSync(new URL('../public/app.js',import.meta.url),'utf8');
 const start=source.indexOf('function updateJobClock(){');
 const end=source.indexOf('\ndocument.addEventListener',start);
 const clock={},wait={};let time=Date.parse('2026-10-21T06:54:46Z');
 const job={status:'running',startedAt:'2026-10-21T06:54:46Z'};
 const context=vm.createContext({displayedJob:job,Date:{now:()=>time,parse:Date.parse},
   document:{querySelector:s=>s==='[data-job-clock]'?clock:wait}});
 vm.runInContext(source.slice(start,end),context);
 context.updateJobClock();assert.match(clock.textContent,/총 0초/);
 time+=65000;context.updateJobClock();assert.match(clock.textContent,/총 1분 5초/);
 assert.match(wait.textContent,/활동 정보를 아직/);assert.doesNotMatch(wait.textContent,/응답 지연/);
 job.lastActivityAt=job.startedAt;time+=60000;context.updateJobClock();assert.match(wait.textContent,/응답 지연/);
 job.lastActivityAt=new Date(time).toISOString();job.waitingFor='외부 도구 응답 대기';
 context.updateJobClock();assert.equal(wait.textContent,'외부 도구 응답 대기');
 job.status='succeeded';const previous=clock.textContent;time+=1000;context.updateJobClock();assert.equal(clock.textContent,previous);
});
