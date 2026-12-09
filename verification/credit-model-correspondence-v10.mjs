import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createHash} from 'node:crypto';
// Compare two independent abstract transition encodings, not actual runtime traces.
const bytes=readFileSync(new URL('./allocation-credit-capacity-sweep-v8.mjs',import.meta.url));
const hash=createHash('sha256').update(bytes).digest('hex');
const source=bytes.toString('utf8');
const start=source.indexOf('function run('),end=source.indexOf('const baseline=explore();');
assert(start>=0&&end>start);
const factory=new Function('assert',source.slice(start,end)+'return {initial,step,inv,ops,key};}\nreturn run;')(assert);
function reference(state,i,op,token,c){
 const old=state.slots[i]; if(token!==old.g)return state;
 const slots=structuredClone(state.slots); let x=slots[i];
 const table={
  'reserve':()=>{if(old.p==='idle'&&state.q>0&&state.m>0)Object.assign(x,{p:'reserved',pending:true});},
  'allocation-ok':()=>{if(!old.pending)return; x.pending=false;x.allocs=1;if(old.p==='reserved'){x.p='queued';x.owned=true;}else {assert.equal(old.p,'terminal');x.drops=1;}},
  'allocation-fail':()=>{if(!old.pending)return;x.pending=false;if(old.p==='reserved')Object.assign(x,{p:'terminal',settled:1});},
  'claim':()=>{if(old.p==='queued'&&state.a>0)x.p='active';},
  'complete':()=>{if(old.p==='active')Object.assign(x,{p:'terminal',settled:1,owned:false,drops:1});},
  'cancel':()=>{if(['idle','reserved','queued','active'].includes(old.p)){x.p='terminal';x.settled=1;if(old.owned){x.owned=false;x.drops=1;}}},
  'retire':()=>{if(old.p==='terminal'&&!old.pending&&!old.owned)x.p='retired';},
  'reuse':()=>{if(old.p==='retired'&&old.g<c.G)slots[i]={g:old.g+1,p:'idle',pending:false,owned:false,settled:0,allocs:0,drops:0};}
 };
 assert(Object.hasOwn(table,op));table[op]();
 // Recompute resource counts from occupancy instead of using incremental deltas.
 return {q:c.Q-slots.filter(s=>s.p==='reserved'||s.p==='queued').length,a:c.A-slots.filter(s=>s.p==='active').length,m:c.M-slots.filter(s=>s.pending||s.owned).length,slots};
}
function run(c,mutant='none'){
 const {initial,step,inv,ops,key}=factory(c);const q=[initial()],seen=new Set([key(q[0])]);let checked=0;
 for(let k=0;k<q.length;k++)for(let i=0;i<c.S;i++)for(const op of ops)for(let token=0;token<=c.G;token++){
   const s=q[k],actual=step(s,i,op,token,mutant),expected=reference(s,i,op,token,c);checked++;
   if(key(actual)!==key(expected))return {mutant,checked,mismatch:{before:s,i,op,token,actual,expected}};
   inv(actual);const id=key(actual);if(!seen.has(id)){seen.add(id);q.push(actual);}
 }
 return {mutant,checked,states:seen.size};
}
const configs=[];for(let Q=0;Q<=2;Q++)for(let A=0;A<=2;A++)for(let M=0;M<=2;M++)configs.push({Q,A,M,G:1,S:2});
configs.push({Q:1,A:1,M:1,G:2,S:2},{Q:1,A:1,M:1,G:0,S:3});
const results=configs.map(c=>({config:c,...run(c)}));for(const r of results)assert(!r.mismatch,JSON.stringify(r));
const controls=['stale-ack','overbook-allocation','late-publish','late-leak','premature-allocation-credit','early-retire'].map(m=>run({Q:1,A:1,M:1,G:1,S:2},m));for(const r of controls)assert(r.mismatch,`undetected ${r.mutant}`);
console.log(JSON.stringify({scope:'abstract model-to-model correspondence only',sourceSHA256:hash,configurations:results.length,checked:results.reduce((a,r)=>a+r.checked,0),states:results.reduce((a,r)=>a+r.states,0),controls,results},null,2));
