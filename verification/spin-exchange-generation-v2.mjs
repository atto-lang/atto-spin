// Bounded reference, not a native-runtime proof. Three one-use exchange IDs, two generations.
function verify() {
  const initial={active:0,phase:['active','staged'],req:[{g:-1,p:0,cb:false,w:0},{g:-1,p:0,cb:false,w:0},{g:-1,p:0,cb:false,w:0}]};
  const clone=s=>JSON.parse(JSON.stringify(s));
  const must=(x,msg)=>{if(!x)throw Error(msg)};
  const live=(s,g)=>s.req.some(r=>r.g===g&&(r.p===1||r.cb));
  function edges(s,m) {
    const a=[];
    function add(op,i,fn){const t=clone(s);fn(t);a.push({op,i,t})}
    if(s.phase[1]==='staged')add('activate',1,t=>{t.phase[0]='draining';t.phase[1]='active';t.active=1});
    if(s.phase[0]==='draining'&&(!live(s,0)||m==='early-retire'))add('retire',0,t=>{t.phase[0]='retired'});
    for(let i=0;i<s.req.length;i++){
      const r=s.req[i];
      if(r.p===0)add('admit',i,t=>{t.req[i]={g:t.active,p:1,cb:false,w:0}});
      if(r.p===1){
        if(!r.cb)add('attach',i,t=>{t.req[i].cb=true});
        add('complete',i,t=>{t.req[i].p=2;t.req[i].w++});
        add('cancel',i,t=>{t.req[i].p=3});
      }
      if(r.p>=2){
        add('repeat-terminal',i,t=>{if(m==='repeat-write')t.req[i].w++});
        add('repeat-admit',i,t=>{if(m==='rebind')t.req[i]={g:t.active,p:1,cb:false,w:0}});
      }
      if(r.cb)add('callback',i,t=>{t.req[i].cb=false;if(m==='late-write'&&r.p>=2)t.req[i].w++});
      else add('repeat-callback',i,()=>{});
    }
    return a;
  }
  function check(s,e){
    const {op,i,t}=e;
    must(t.phase.filter(x=>x==='active').length===1&&t.phase[t.active]==='active','unique active generation');
    for(let k=0;k<s.req.length;k++){
      const b=s.req[k],r=t.req[k];
      must(r.w===Number(r.p===2),'exactly one response iff completed');
      if(b.p!==0)must(r.g===b.g,'immutable generation identity');
      if(b.p>=2)must(r.p===b.p,'terminal identity cannot reopen');
      if(r.p===1||r.cb)must(['active','draining'].includes(t.phase[r.g]),'live request or callback retains generation');
      if(k!==i||op==='activate'||op==='retire')must(JSON.stringify(r)===JSON.stringify(b),'unrelated request unchanged');
      if(op==='admit'&&k===i)must(r.g===s.active&&b.p===0,'admit to active generation');
      if(k===i&&['repeat-terminal','repeat-admit','repeat-callback'].includes(op))must(JSON.stringify(r)===JSON.stringify(b),'duplicate event is inert');
    }
  }
  function explore(m){
    const q=[initial],seen=new Set([JSON.stringify(initial)]),ops=new Set();let transitions=0;
    for(let k=0;k<q.length;k++)for(const e of edges(q[k],m)){
      check(q[k],e);transitions++;ops.add(e.op);
      const key=JSON.stringify(e.t);if(!seen.has(key)){seen.add(key);q.push(e.t)}
    }
    must(ops.size===10,'transition coverage');
    return {states:seen.size,transitions,operations:[...ops].sort()};
  }
  const result=explore();
  const mutants={'early-retire':'live request or callback retains generation','repeat-write':'exactly one response iff completed','rebind':'terminal identity cannot reopen','late-write':'exactly one response iff completed'};
  const rejected={};
  for(const [m,reason] of Object.entries(mutants)){
    try{explore(m);throw Error('mutation survived '+m)}catch(e){must(e.message===reason||(m==='rebind'&&e.message==='immutable generation identity'),'unexpected mutation result '+m+': '+e.message);rejected[m]=e.message;}
  }
  return {...result,rejected};
}
console.log(JSON.stringify(verify()));
