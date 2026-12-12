// Bounded abstract model, not a proof of native runtime refinement.
import assert from 'node:assert/strict';
const initial = {active: 0, phase: ['active','empty','empty'], leases:[0,0,0], compatible:[true,false,false]};
function transitions(s, mutant) {
  const out = [];
  const add = (op,i,edit) => {const t=structuredClone(s);edit(t);out.push({op,i,t});};
  for(let i=0;i<3;i++) {
    const p=s.phase[i];
    if(p==='empty') for(const compatible of [false,true]) add('stage',i,t=>{t.phase[i]='staged';t.compatible[i]=compatible;});
    if(p==='staged') {
      add('validate',i,t=>{t.phase[i]='validated';});
      add('fail',i,t=>{t.phase[i]='retired';if(mutant==='failed-publish')t.active=i;});
    }
    if(p==='validated') add('activate',i,t=>{t.phase[t.active]='draining';t.phase[i]='active';t.active=i;});
    if(p==='draining' && (s.compatible[i] && s.compatible[s.active] || mutant==='incompatible-rollback')) add('rollback',i,t=>{t.phase[t.active]='draining';t.phase[i]='active';t.active=i;});
    if((p==='active'||(mutant==='draining-admission'&&p==='draining'))&&s.leases[i]<2) add('admit',i,t=>{t.leases[i]++;});
    if(s.leases[i]>0) add('release',i,t=>{t.leases[i]--;});
    if(p==='draining'&&(s.leases[i]===0||mutant==='early-retire')) add('retire',i,t=>{t.phase[i]='retired';});
  }
  return out;
}
function check(s, {op,i,t}) {
  assert.equal(t.phase.filter(x=>x==='active').length,1,'one active');
  assert.equal(t.phase[t.active],'active','active identity');
  for(let j=0;j<3;j++) {
    assert.ok(t.leases[j]>=0&&t.leases[j]<=2,'bounded leases');
    assert.ok(t.leases[j]===0||['active','draining'].includes(t.phase[j]),'live lease retains generation');
    assert.equal(t.leases[j]-s.leases[j],j===i?(op==='admit'?1:op==='release'?-1:0):0,'lease conservation');
    if(s.phase[j]==='retired')assert.equal(t.phase[j],'retired','no identity reuse');
  }
  if(op==='admit')assert.equal(i,s.active,'admission uses active generation');
  if(op==='rollback')assert.ok(s.compatible[i]&&s.compatible[s.active],'compatible rollback');
  if(!['activate','rollback'].includes(op))assert.equal(t.active,s.active,'no publication outside activation');
}
function explore(mutant) {
  const queue=[initial],seen=new Set([JSON.stringify(initial)]);let edges=0;const coverage=new Set();
  for(let k=0;k<queue.length;k++)for(const edge of transitions(queue[k],mutant)) {
    check(queue[k],edge);edges++;coverage.add(edge.op);const key=JSON.stringify(edge.t);
    if(!seen.has(key)){seen.add(key);queue.push(edge.t);}
  }
  assert.deepEqual([...coverage].sort(),['activate','admit','fail','release','retire','rollback','stage','validate']);
  return {states:seen.size,edges};
}
const result=explore();
assert.ok(result.states>100&&result.edges>100);
for(const [mutant,reason] of [['failed-publish','active identity'],['incompatible-rollback','compatible rollback'],['draining-admission','admission uses active generation'],['early-retire','live lease retains generation']]) {
  assert.throws(()=>explore(mutant),{message:new RegExp(reason)},mutant);
}
console.log(JSON.stringify({...result,mutants_rejected:4,scope:'bounded abstract model'}));
