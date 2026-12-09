// Host-only exhaustive finite-state model; not compiled Atto evidence.
function verifyRequestLifecycle(){
  // Abstract finite-state specification, not an implementation of the HTTP runtime.
  const initial={generation:0,phase:"supervisor",hooks:0,owner:"supervisor",terminal:0,retired:0};
  const actions=["allow","stop","reply_continue","throw","dispatch","claim","respond","cancel","retire","reuse","stale_claim","stale_respond"];
  const same=(a,b)=>JSON.stringify(a)===JSON.stringify(b);
  function step(s,a,mutant=0){
    const n={...s};
    const transfer=(owner)=>{n.phase="queued";n.owner=owner;};
    const finish=()=>{n.phase="terminal";n.owner="none";n.terminal++;};
    if(a==="stale_claim"||a==="stale_respond"){
      if(mutant===1&&s.generation>0&&s.phase==="queued")n.phase="actor";
      return n;
    }
    if(a==="allow"&&s.phase==="supervisor"&&s.hooks<2)n.hooks++;
    else if(["stop","reply_continue","throw"].includes(a)&&s.phase==="supervisor"&&s.hooks<2){n.hooks++;transfer("framework");}
    else if(a==="dispatch"&&s.phase==="supervisor"&&s.hooks===2)transfer("handler");
    else if(a==="claim"&&s.phase==="queued")n.phase="actor";
    else if(a==="respond"&&s.phase==="actor")finish();
    else if(a==="cancel"&&["supervisor","queued","actor"].includes(s.phase))finish();
    else if(a==="retire"&&s.phase==="terminal"){n.phase="retired";n.retired++;}
    else if(a==="reuse"&&s.phase==="retired"&&s.generation<2)return {...initial,generation:s.generation+1};
    if(mutant===2&&a==="allow"&&s.phase==="queued")n.hooks++;
    if(mutant===3&&a==="respond"&&s.phase==="terminal")n.terminal++;
    if(mutant===4&&a==="reuse"&&s.phase==="actor"&&s.generation<2)return {...initial,generation:s.generation+1};
    return n;
  }
  function invariant(s,a,n){
    if(n.generation!==s.generation)return a==="reuse"&&s.phase==="retired"&&s.retired===1&&s.terminal===1&&n.generation===s.generation+1&&same(n,{...initial,generation:n.generation});
    if(n.terminal<0||n.terminal>1||n.retired<0||n.retired>1||n.hooks<0||n.hooks>2)return false;
    if(n.phase==="supervisor"&&n.owner!=="supervisor")return false;
    if(["queued","actor"].includes(n.phase)&&!["handler","framework"].includes(n.owner))return false;
    if(["terminal","retired"].includes(n.phase)!==(n.terminal===1&&n.owner==="none"))return false;
    if((n.phase==="retired")!==(n.retired===1))return false;
    if(s.phase!=="supervisor"&&n.hooks!==s.hooks)return false;
    if(s.phase==="retired"&&!same(s,n))return false;
    if(s.phase==="terminal"&&a!=="retire"&&!same(s,n))return false;
    if(a.startsWith("stale_")&&!same(s,n))return false;
    if(n.terminal<s.terminal||n.retired<s.retired)return false;
    if(s.phase==="queued"&&n.phase==="actor"&&a!=="claim")return false;
    return true;
  }
  const queue=[initial],seen=new Set([JSON.stringify(initial)]);let checked=0,rejected=0;
  for(let i=0;i<queue.length;i++)for(const a of actions){
    const s=queue[i],n=step(s,a);checked++;
    if(!invariant(s,a,n))throw Error("invariant "+JSON.stringify({s,a,n}));
    if(same(s,n))rejected++;
    const key=JSON.stringify(n);if(!seen.has(key)){seen.add(key);queue.push(n);}
  }
  let controls=0;
  for(let m=1;m<=4;m++){
    let caught=false;
    for(const s of queue)for(const a of actions)if(!invariant(s,a,step(s,a,m)))caught=true;
    if(!caught)throw Error("mutation not detected "+m);controls++;
  }
  return {states:seen.size,transitions:checked,noChange:rejected,negativeControls:controls,generations:3,maxHooks:2};
}
console.log(JSON.stringify(verifyRequestLifecycle()));
