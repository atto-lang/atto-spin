import assert from 'node:assert/strict';
// Abstract request slots, separate reservation and publication, allocation failure.
// All events are atomic; no implementation, fairness or memory-ordering proof.
const P=['idle','reserved','queued','running','terminal','retired'];
const initial=()=>({slots:Array.from({length:2},()=>({p:0,g:0,settled:0})),credits:1,actors:1});
const ops=['reserve','publish','allocFail','claim','complete','cancel','retire','reuse'];
const actions=[0,1].flatMap(i=>[0,1].flatMap(g=>ops.map(op=>({i,g,op}))));
const key=s=>JSON.stringify(s), eq=(a,b)=>key(a)===key(b);
function step(s,{i,g,op},mutant=0){
  const x=s.slots[i]; if(x.g!==g && !(mutant===5&&op==='publish'))return s;
  const n=structuredClone(s), y=n.slots[i];
  const settle=()=>{if(x.p===1||x.p===2)n.credits++; if(x.p===3)n.actors++; y.p=4;y.settled++;};
  switch(op){
    case 'reserve':if(x.p===0&&n.credits>0){y.p=1;n.credits--;}break;
    case 'publish':if(x.p===1){y.p=2;if(mutant===1)n.credits++;}break;
    case 'allocFail':if(x.p===1){settle();if(mutant===2)n.credits--;}break;
    case 'claim':if(x.p===2&&n.actors>0){y.p=3;n.credits++;n.actors--;}break;
    case 'complete':if(x.p===3)settle();else if(mutant===3&&x.p===4)y.settled++;break;
    case 'cancel':if(x.p<4){settle();if(mutant===4&&x.p===3)n.actors++;}break;
    case 'retire':if(x.p===4)y.p=5;break;
    case 'reuse':if(x.p===5&&g===0){y.p=0;y.g=1;y.settled=0;}break;
    default:throw Error(op);
  }return eq(n,s)?s:n;
}
function valid(s,a,n){
  const x=s.slots[a.i],y=n.slots[a.i];
  if(n.credits<0||n.actors<0||n.credits+n.slots.filter(z=>z.p===1||z.p===2).length!==1||n.actors+n.slots.filter(z=>z.p===3).length!==1)return false;
  if(!eq(s.slots[1-a.i],n.slots[1-a.i]))return false;
  if(n.slots.some(z=>!Number.isInteger(z.p)||z.p<0||z.p>=P.length||![0,1].includes(z.g)||z.settled!==Number(z.p>=4)))return false;
  if(a.g!==x.g)return eq(s,n);
  const dest={reserve:x.p===0&&s.credits>0?1:null,publish:x.p===1?2:null,allocFail:x.p===1?4:null,claim:x.p===2&&s.actors>0?3:null,complete:x.p===3?4:null,cancel:x.p<4?4:null,retire:x.p===4?5:null,reuse:x.p===5&&x.g===0?0:null}[a.op];
  if(dest===null)return eq(s,n);
  return y.p===dest&&y.g===x.g+Number(a.op==='reuse')&&!eq(s,n);
}
const states=[initial()],seen=new Set(states.map(key)),coverage=Object.fromEntries(ops.map(op=>[op,0]));let transitions=0,stale=0;
for(let j=0;j<states.length;j++)for(const a of actions){const s=states[j],n=step(s,a);assert(valid(s,a,n),JSON.stringify({s,a,n}));transitions++;if(a.g!==s.slots[a.i].g)stale++;if(!eq(s,n))coverage[a.op]++;if(!seen.has(key(n))){seen.add(key(n));states.push(n);}}
assert(Object.values(coverage).every(v=>v>0)&&stale>0);
const mutants=['publish_returns_credit_early','allocation_failure_leaks_credit','duplicate_completion','cancel_releases_actor_twice','stale_publish'];
const controls=mutants.map((name,i)=>{for(const s of states)for(const a of actions){const n=step(s,a,i+1);if(!valid(s,a,n))return {name,detected:true,witness:{s,a,n}};}throw Error('survived '+name);});
console.log(JSON.stringify({scope:'two slots, two generations, one queue credit, one actor credit, abstract atomic transitions',states:states.length,transitions,stale,coverage,controls},null,2));
