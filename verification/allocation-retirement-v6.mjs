import assert from 'node:assert/strict';
// Abstract split-phase allocation acknowledgement. No runtime correspondence claim.
const ops=['reserve','allocation-ok','allocation-fail','claim','complete','cancel','retire','reuse'];
const initial=()=>({g:0,p:'idle',pending:false,owned:false,settled:0,allocs:0,drops:0});
const key=s=>JSON.stringify(s);
function step(s,op,token,mutant='none'){
  if(token!==s.g && !(mutant==='stale-ack'&&op==='allocation-ok'))return s;
  const n={...s};
  switch(op){
    case 'reserve': if(s.p!=='idle')return s;n.p='reserved';n.pending=true;break;
    case 'allocation-ok':
      if(!s.pending)return s;
      n.pending=false;n.allocs++;
      if(s.p==='reserved'){n.p='queued';n.owned=true;}
      else if(s.p==='terminal'){
        if(mutant==='late-publish'){n.p='queued';n.owned=true;}
        else if(mutant!=='late-leak')n.drops++;
      } else throw Error('unreachable acknowledgement');
      break;
    case 'allocation-fail':
      if(!s.pending)return s;n.pending=false;
      if(s.p==='reserved'){n.p='terminal';n.settled++;}
      break;
    case 'claim':if(s.p!=='queued')return s;n.p='active';break;
    case 'complete':if(s.p!=='active')return s;n.p='terminal';n.settled++;if(s.owned){n.owned=false;n.drops++;}break;
    case 'cancel':
      if(!['idle','reserved','queued','active'].includes(s.p))return s;
      n.p='terminal';n.settled++;if(s.owned){n.owned=false;n.drops+=mutant==='double-drop'?2:1;}break;
    case 'retire':if(s.p!=='terminal'||(s.pending&&mutant!=='early-retire')||s.owned)return s;n.p='retired';break;
    case 'reuse':if(s.p!=='retired'||s.g===2)return s;return {...initial(),g:s.g+1};
  }
  return n;
}
function invariant(s){
  assert(s.g>=0&&s.g<=2);
  assert.equal(s.settled,['terminal','retired'].includes(s.p)?1:0,'terminal settlement');
  assert.equal(s.owned,['queued','active'].includes(s.p),'allocation ownership');
  assert.equal(s.allocs-s.drops,Number(s.owned),'allocation conservation');
  assert(s.drops>=0&&s.allocs>=0&&s.allocs<=1,'allocation count');
  assert(!s.pending||['reserved','terminal'].includes(s.p),'pending allocation cannot retire');
  assert(s.p!=='reserved'||s.pending,'reservation requires pending allocation');
  if(s.p==='retired')assert(!s.pending&&!s.owned&&s.allocs===s.drops,'retirement requires acknowledged cleanup');
}
function explore(mutant='none'){
  const queue=[{s:initial(),trace:[]}],seen=new Set([key(queue[0].s)]);let transitions=0,stale=0,late=0;
  for(let i=0;i<queue.length;i++){
    const {s,trace}=queue[i];
    for(const op of ops)for(let token=0;token<=2;token++){
      transitions++;
      const n=step(s,op,token,mutant),next=[...trace,{op,token}];
      try{
        invariant(n);
        if(token!==s.g){stale++;assert.deepEqual(n,s,'stale generation changes state');}
        if(s.p==='terminal'&&s.pending&&token===s.g&&op==='allocation-ok'){late++;assert.equal(n.p,'terminal');assert.equal(n.drops,s.drops+1);}
        if(n.g!==s.g)assert(s.p==='retired'&&!s.pending&&!s.owned,'reuse requires quiescence');
      }catch(error){return {mutant,violation:error.message,trace:next};}
      const k=key(n);if(!seen.has(k)){seen.add(k);queue.push({s:n,trace:next});}
    }
  }
  return {mutant,states:seen.size,transitions,stale,late};
}
const baseline=explore();assert(!baseline.violation,JSON.stringify(baseline));
const controls=['stale-ack','late-publish','late-leak','double-drop','early-retire'].map(explore);
for(const c of controls)assert(c.violation,`undetected ${c.mutant}`);
console.log(JSON.stringify({scope:'abstract single slot, three generations, atomic events, host only',baseline,controls},null,2));
