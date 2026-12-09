// Host-only bounded model of alloc reserve/append; not compiled Atto guest evidence.
function verify() {
  const MAX=9223372036854775807n;
  function plan(len,cap,extra,limit,budget) {
    if (len<0n||cap<len||extra<0n||limit<cap||limit>MAX||budget<cap||budget>MAX) return {kind:"invalid"};
    if(extra>limit-len) return {kind:"limit"};
    const need=len+extra;
    if(need<=cap) return {kind:"reuse",next:cap};
    // Clamp doubling before multiplication; account for coexistence of old and new allocations.
    const doubled=cap>limit-cap?limit:cap+cap;
    const next=need>doubled?need:doubled;
    if(next>budget-cap) return {kind:"budget"};
    return {kind:"grow",next};
  }
  function transition(s, extra, available, fault, mutation=0) {
    const p=plan(BigInt(s.len),BigInt(s.cap),BigInt(extra),BigInt(s.limit),BigInt(available));
    if(p.kind!=="grow"&&p.kind!=="reuse") return {ok:false,state:s};
    if(p.kind==="grow"&&fault) return {ok:false,state:mutation===1?{...s,cap:Number(p.next)}:s};
    return {ok:true,state:{...s,len:s.len+extra,cap:mutation===2?s.cap:Number(p.next),data:mutation===3?s.data:s.data+"x".repeat(extra)}};
  }
  function invariant(s,extra,budget,fault,t) {
    const a=t.state;
    if(!t.ok) return a===s;
    return a.len===s.len+extra&&a.len<=a.cap&&a.cap<=s.limit&&a.data===s.data+"x".repeat(extra)&&
      (a.cap===s.cap||(!fault&&s.cap+a.cap<=budget));
  }
  let checked=0, successes=0,rejections=0;
  for(let limit=0;limit<=16;limit++)for(let cap=0;cap<=limit;cap++)for(let len=0;len<=cap;len++)
    for(let extra=0;extra<=limit+1;extra++)for(let budget=cap;budget<=2*limit;budget++)for(const fault of [false,true]){
      const s={len,cap,limit,data:"a".repeat(len)};
      const t=transition(s,extra,budget,fault);
      if(!invariant(s,extra,budget,fault,t))throw Error("transition invariant");
      const need=len+extra;
      const next=need<=cap?cap:Math.max(need,Math.min(limit,2*cap));
      const expected=need<=limit&&(need<=cap||(!fault&&cap+next<=budget));
      if(t.ok!==expected)throw Error("independent admission oracle");
      checked++; if(t.ok)successes++;else rejections++;
    }
  let boundary=0;
  for(const limit of [0n,1n,MAX-1n,MAX])for(const cap of [0n,1n,limit/2n,limit])for(const len of [0n,cap])for(const extra of [0n,1n,MAX-len,MAX])for(const budget of [cap,MAX]){
    if(cap>limit)continue;
    const p=plan(len,cap,extra,limit,budget);
    if(p.kind==="grow"||p.kind==="reuse"){
      if(p.next< len+extra||p.next>limit||p.next>MAX)throw Error("i64 bounds");
      if(p.kind==="grow"&&cap+p.next>budget)throw Error("transient budget");
    }
    boundary++;
  }
  const s={len:1,cap:1,limit:8,data:"a"};
  const controls=[[1,true,1],[1,false,2],[1,false,3]];
  let caught=0;
  for(const [extra,fault,mutation] of controls){
    if(!invariant(s,extra,8,fault,transition(s,extra,8,fault,mutation)))caught++;
  }
  if(caught!==controls.length)throw Error("mutation escaped");
  const result={checked,successes,rejections,boundary,negativeControls:caught};
  return result;
}
console.log(JSON.stringify(verify()));
