// Host-only bounded state exploration. No compiler/runtime correspondence claim.
// Two exchange slots, two generations per slot, two middleware hooks, one
// queued transfer and one active actor globally. Actions are atomic abstract
// events; there is no fairness, progress, memory-ordering, or transport proof.
import assert from 'node:assert/strict';

const SLOTS = 2, MAX_GEN = 1, MAX_HOOKS = 2, CAPACITY = 1;
const fresh = (gen = 0) => ({gen, phase:'supervisor', owner:'supervisor', hooks:0, settled:0, retired:0});
const initial = Array.from({length:SLOTS}, () => fresh());
const ops = ['allow','stop','reply_continue','throw','dispatch','claim','respond','cancel','retire','reuse'];
const actions = Array.from({length:SLOTS}, (_,slot) =>
  Array.from({length:MAX_GEN+1}, (_,gen) => ops.map(op => ({slot,gen,op}))).flat()).flat();
const key = s => JSON.stringify(s);
const equal = (a,b) => key(a) === key(b);
const count = (s,phase) => s.filter(x=>x.phase===phase).length;
const live = p => ['supervisor','queued','actor'].includes(p);

function step(s,a,mutant=0) {
  const x=s[a.slot], {op,gen}=a;
  if(gen!==x.gen && !(mutant===1 && op==='claim')) return s;
  const y={...x};
  const next=()=>s.map((v,i)=>i===a.slot?y:v);
  const queue = owner => {y.phase='queued'; y.owner=owner;};
  const settle = () => {y.phase='terminal'; y.owner='none'; y.settled++;};
  switch(op) {
    case 'allow':
      if ((x.phase==='supervisor' && x.hooks<MAX_HOOKS) || (mutant===2 && x.phase==='queued')) y.hooks++;
      break;
    case 'stop': case 'reply_continue': case 'throw':
      if (x.phase==='supervisor' && x.hooks<MAX_HOOKS && (count(s,'queued')<CAPACITY || mutant===5)) {y.hooks++; queue('framework');}
      break;
    case 'dispatch':
      if (x.phase==='supervisor' && x.hooks===MAX_HOOKS && (count(s,'queued')<CAPACITY || mutant===5)) queue('handler');
      break;
    case 'claim':
      if(x.phase==='queued' && (count(s,'actor')<CAPACITY || mutant===6)) y.phase='actor';
      break;
    case 'respond':
      if(x.phase==='actor') settle();
      else if(mutant===3 && x.phase==='terminal') y.settled++;
      break;
    case 'cancel': if(live(x.phase)) settle(); break;
    case 'retire': if(x.phase==='terminal') {y.phase='retired'; y.retired++;} break;
    case 'reuse':
      if ((x.phase==='retired'||(mutant===4 && x.phase==='actor')) && x.gen<MAX_GEN) return s.map((v,i)=>i===a.slot?fresh(x.gen+1):v);
      break;
    default: throw Error('unknown operation');
  }
  if(mutant===7 && op==='cancel' && live(x.phase) && gen===x.gen) {
    // Wrong-slot settlement: update the other exchange as well.
    return next().map((v,i)=>i===a.slot?v:{...v,phase:'terminal',owner:'none',settled:v.settled+1});
  }
  return equal(x,y)?s:next();
}

// Independent admission specification: an action may alter exactly its named
// slot iff all its preconditions are satisfied. State shape and phase edges
// are checked separately from the transition implementation.
function admitted(s,a) {
  const x=s[a.slot];
  if(a.gen!==x.gen) return false;
  const conditions = {
    allow: x.phase==='supervisor' && x.hooks<MAX_HOOKS,
    stop: x.phase==='supervisor' && x.hooks<MAX_HOOKS && count(s,'queued')<CAPACITY,
    reply_continue: x.phase==='supervisor' && x.hooks<MAX_HOOKS && count(s,'queued')<CAPACITY,
    throw: x.phase==='supervisor' && x.hooks<MAX_HOOKS && count(s,'queued')<CAPACITY,
    dispatch: x.phase==='supervisor' && x.hooks===MAX_HOOKS && count(s,'queued')<CAPACITY,
    claim: x.phase==='queued' && count(s,'actor')<CAPACITY,
    respond: x.phase==='actor', cancel: live(x.phase), retire: x.phase==='terminal',
    reuse: x.phase==='retired' && x.gen<MAX_GEN,
  };
  return conditions[a.op];
}

function invariant(s,a,n) {
  const x=s[a.slot],y=n[a.slot];
  if(n.length!==SLOTS || count(n,'queued')>CAPACITY || count(n,'actor')>CAPACITY) return false;
  for(let i=0;i<SLOTS;i++) {
    const v=n[i];
    if(i!==a.slot && !equal(s[i],v)) return false;
    if(!Number.isInteger(v.gen)||v.gen<0||v.gen>MAX_GEN||v.hooks<0||v.hooks>MAX_HOOKS||!Number.isInteger(v.hooks)) return false;
    if(!['supervisor','queued','actor','terminal','retired'].includes(v.phase)) return false;
    if(v.phase==='supervisor' && v.owner!=='supervisor') return false;
    if(['queued','actor'].includes(v.phase) && !['handler','framework'].includes(v.owner)) return false;
    const done=['terminal','retired'].includes(v.phase);
    if(v.settled!==Number(done)||v.retired!==Number(v.phase==='retired')||(done!==(v.owner==='none'))) return false;
  }
  if(!admitted(s,a)) return equal(s,n);
  if(equal(s,n)) return false;
  if(a.op==='reuse') return x.settled===1&&x.retired===1&&equal(y,fresh(x.gen+1));
  if(y.gen!==x.gen) return false;
  const expectedPhase = {allow:'supervisor',stop:'queued',reply_continue:'queued',throw:'queued',dispatch:'queued',claim:'actor',respond:'terminal',cancel:'terminal',retire:'retired'}[a.op];
  if(y.phase!==expectedPhase) return false;
  const increment=['allow','stop','reply_continue','throw'].includes(a.op)?1:0;
  if(y.hooks!==x.hooks+increment) return false;
  const expectedOwner = ['stop','reply_continue','throw'].includes(a.op)?'framework':a.op==='dispatch'?'handler':['respond','cancel','retire'].includes(a.op)?'none':x.owner;
  return y.owner===expectedOwner;
}

const queue=[initial], seen=new Set([key(initial)]);
let checked=0, unchanged=0, stale=0, queueFull=0, actorFull=0, reused=0;
for(let i=0;i<queue.length;i++) {
  const s=queue[i];
  for(const a of actions) {
    const n=step(s,a), x=s[a.slot];
    assert(invariant(s,a,n),JSON.stringify({s,a,n}));
    checked++;
    if(equal(s,n)) unchanged++;
    if(a.gen!==x.gen) stale++;
    if(a.gen===x.gen&&x.phase==='supervisor'&&count(s,'queued')===CAPACITY&&(['stop','reply_continue','throw'].includes(a.op)&&x.hooks<MAX_HOOKS||a.op==='dispatch'&&x.hooks===MAX_HOOKS)) queueFull++;
    if(a.gen===x.gen&&a.op==='claim'&&x.phase==='queued'&&count(s,'actor')===CAPACITY) actorFull++;
    if(a.op==='reuse'&&!equal(s,n)) reused++;
    const k=key(n); if(!seen.has(k)) {seen.add(k);queue.push(n);}
  }
}
const mutants=['stale_generation_claim','late_middleware','duplicate_settlement','premature_reuse','queue_over_capacity','actor_over_capacity','cross_slot_settlement'];
const controls=mutants.map((name,i)=>{
  let witness=null;
  outer:for(const s of queue)for(const a of actions)if(!invariant(s,a,step(s,a,i+1))) {witness={state:s,action:a};break outer;}
  assert(witness,`negative control escaped: ${name}`);
  return {name,detected:true,witness};
});
assert(stale>0&&queueFull>0&&actorFull>0&&reused>0,'coverage vacuous');
console.log(JSON.stringify({scope:{slots:SLOTS,generations:MAX_GEN+1,hooks:MAX_HOOKS,queueCapacity:CAPACITY,actorCapacity:CAPACITY},states:seen.size,transitions:checked,unchanged,staleGenerationChecks:stale,queueFullChecks:queueFull,actorFullChecks:actorFull,reuseTransitions:reused,negativeControls:controls},null,2));
