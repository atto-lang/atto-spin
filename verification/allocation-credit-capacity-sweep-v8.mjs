import assert from 'node:assert/strict';
// Abstract, atomic event model; not implementation or memory-ordering evidence.
function run({Q,A,M,G,S}) {
const fresh=(g=0)=>({g,p:'idle',pending:false,owned:false,settled:0,allocs:0,drops:0});
const initial=()=>({q:Q,a:A,m:M,slots:Array.from({length:S},()=>fresh())});
const ops=['reserve','allocation-ok','allocation-fail','claim','complete','cancel','retire','reuse'];
const key=x=>JSON.stringify(x);
function step(s,i,op,token,mutant='none'){
 const x=s.slots[i];
 if(token!==x.g&&!(mutant==='stale-ack'&&op==='allocation-ok'))return s;
 const n=structuredClone(s),y=n.slots[i];
 const settle=()=>{y.p='terminal';y.settled++;};
 const drop=()=>{y.owned=false;y.drops++;n.m++;};
 switch(op){
 case 'reserve':if(x.p!=='idle'||!s.q||(!s.m&&mutant!=='overbook-allocation'))return s;
   n.q--;n.m--;y.p='reserved';y.pending=true;break;
 case 'allocation-ok':if(!x.pending)return s;
   y.pending=false;y.allocs++;
   if(x.p==='reserved'){y.p='queued';y.owned=true;}
   else if(x.p==='terminal'){if(mutant==='late-publish'){y.p='queued';y.owned=true;}else if(mutant!=='late-leak'){y.drops++;n.m++;}}
   else throw Error('unexpected pending phase');break;
 case 'allocation-fail':if(!x.pending)return s;y.pending=false;n.m++;
   if(x.p==='reserved'){n.q++;settle();}break;
 case 'claim':if(x.p!=='queued'||!s.a)return s;n.q++;n.a--;y.p='active';break;
 case 'complete':if(x.p!=='active')return s;n.a++;drop();settle();break;
 case 'cancel':if(!['idle','reserved','queued','active'].includes(x.p))return s;
   if(['reserved','queued'].includes(x.p))n.q++;
   if(x.p==='active')n.a++;
   if(x.owned)drop();
   if(x.pending&&mutant==='premature-allocation-credit')n.m++;
   settle();break;
 case 'retire':if(x.p!=='terminal'||x.owned||(x.pending&&mutant!=='early-retire'))return s;y.p='retired';break;
 case 'reuse':if(x.p!=='retired'||x.g===G)return s;n.slots[i]=fresh(x.g+1);break;
 }
 return n;
}
function inv(s){
 assert.equal(s.q+s.slots.filter(x=>['reserved','queued'].includes(x.p)).length,Q,'mailbox credit');
 assert.equal(s.a+s.slots.filter(x=>x.p==='active').length,A,'actor credit');
 assert.equal(s.m+s.slots.filter(x=>x.pending||x.owned).length,M,'allocation credit');
 for(const [v,max] of [[s.q,Q],[s.a,A],[s.m,M]])assert(Number.isInteger(v)&&v>=0&&v<=max,'credit bounds');
 for(const x of s.slots){
  assert.equal(x.settled,Number(['terminal','retired'].includes(x.p)),'settlement');
  assert.equal(x.owned,['queued','active'].includes(x.p),'ownership');
  assert.equal(x.allocs-x.drops,Number(x.owned),'allocation conservation');
  assert(x.allocs>=0&&x.allocs<=1&&x.drops>=0,'allocation count');
  assert(!x.pending||['reserved','terminal'].includes(x.p),'pending only reserved or terminal');
  assert(x.p!=='reserved'||x.pending,'reservation has pending acknowledgement');
  assert(x.p!=='retired'||(!x.pending&&!x.owned&&x.allocs===x.drops),'retirement quiescence');
  assert(x.g>=0&&x.g<=G);
 }
}
function explore(mutant='none'){
 const start=initial(),queue=[{s:start,trace:[]}],seen=new Set([key(start)]);
 let transitions=0,stale=0,blockedByAllocation=0,lateAcks=0;
 for(let k=0;k<queue.length;k++){
  const {s,trace}=queue[k];
  for(let i=0;i<S;i++)for(const op of ops)for(let token=0;token<=G;token++){
   const x=s.slots[i],n=step(s,i,op,token,mutant),t=[...trace,{i,op,token}];transitions++;
   try{
    inv(n);
    if(token!==x.g){stale++;assert.deepEqual(n,s,'stale token changes state');}
    for(let j=0;j<S;j++)if(j!==i)assert.deepEqual(n.slots[j],s.slots[j],'other slot changed');
    if(token===x.g&&op==='reserve'&&x.p==='idle'&&s.q>0&&s.m===0){blockedByAllocation++;assert.deepEqual(n,s,'physical allocator overbooked');}
    if(token===x.g&&op==='allocation-ok'&&x.p==='terminal'&&x.pending){lateAcks++;assert.equal(n.slots[i].p,'terminal');assert.equal(n.m,s.m+1);}
   }catch(e){return {mutant,violation:e.message,trace:t};}
   const id=key(n);if(!seen.has(id)){seen.add(id);queue.push({s:n,trace:t});}
  }
 }
 return {mutant,states:seen.size,transitions,stale,blockedByAllocation,lateAcks};
}
const baseline=explore();assert(!baseline.violation,JSON.stringify(baseline));
return {Q,A,M,G,S,...baseline};
}
const configs=[];
for(let Q=0;Q<=2;Q++)for(let A=0;A<=2;A++)for(let M=0;M<=2;M++)configs.push({Q,A,M,G:1,S:2});
configs.push({Q:1,A:1,M:1,G:2,S:2},{Q:1,A:1,M:1,G:0,S:3});
const results=configs.map(run);
console.log(JSON.stringify({scope:'abstract finite capacity sweep; no runtime correspondence',configurations:results.length,totalStates:results.reduce((n,r)=>n+r.states,0),totalTransitions:results.reduce((n,r)=>n+r.transitions,0),totalStale:results.reduce((n,r)=>n+r.stale,0),results},null,2));
