// Finite reference: three never-reused generation IDs, two abstract revisions, two leases per ID.
// Rollback stages historical content in a fresh ID; publication compares the expected serving ID.
function verify(){
  const init={active:0,phase:['active','empty','empty'],lease:[0,0,0],rev:[1,0,0],compatible:[true,false,false],expected:[-1,-1,-1],rollback:[false,false,false],published:[true,false,false]};
  const copy=s=>JSON.parse(JSON.stringify(s));
  const must=(x,m)=>{if(!x)throw Error(m)};
  function edges(s,m){
    const out=[];const add=(op,i,fn)=>{const t=copy(s);fn(t);out.push({op,i,t})};
    for(let i=0;i<3;i++){
      const p=s.phase[i];
      if(p==='empty'){
        for(const rev of [1,2])for(const ok of [true,false])add('stage',i,t=>{t.phase[i]='staged';t.rev[i]=rev;t.compatible[i]=ok;t.expected[i]=s.active});
        for(let j=0;j<3;j++)if(j!==s.active&&s.published[j]&&s.rev[j]!==s.rev[s.active]&&(s.compatible[j]&&s.compatible[s.active]||m==='incompatible-rollback'))add('stage-rollback',i,t=>{t.phase[i]='staged';t.rev[i]=s.rev[j];t.compatible[i]=s.compatible[j];t.expected[i]=s.active;t.rollback[i]=true});
      }
      if(p==='staged'){add('validate',i,t=>{t.phase[i]='validated'});add('fail',i,t=>{t.phase[i]='retired';if(m==='failed-publish')t.active=i})}
      if(p==='validated'){
        add('abort',i,t=>{t.phase[i]='retired'});
        if(s.expected[i]===s.active||m==='stale-publish')add('activate',i,t=>{t.phase[t.active]='draining';t.phase[i]='active';t.active=i;t.published[i]=true});
      }
      if(m==='resurrect'&&p==='draining')add('activate',i,t=>{t.phase[t.active]='draining';t.phase[i]='active';t.active=i});
      if((p==='active'||m==='drain-admit'&&p==='draining')&&s.lease[i]<2)add('admit',i,t=>{t.lease[i]++});
      if(s.lease[i]>0)add('release',i,t=>{t.lease[i]--});
      if(p==='draining'&&(s.lease[i]===0||m==='early-retire'))add('retire',i,t=>{t.phase[i]='retired'});
    }
    return out;
  }
  function check(s,{op,i,t}){
    must(t.phase.filter(x=>x==='active').length===1&&t.phase[t.active]==='active','one active identity');
    if(op==='activate'){must(s.phase[i]==='validated'&&!s.published[i],'fresh validated generation');must(s.expected[i]===s.active,'publication compares expected epoch');}
    else must(t.active===s.active,'failed or staged operation cannot publish');
    if(op==='stage-rollback')must(s.compatible[s.active]&&t.compatible[i]&&s.published.some((v,j)=>v&&j!==s.active&&s.rev[j]===t.rev[i]&&s.rev[j]!==s.rev[s.active]),'compatible historical revision');
    if(op==='admit')must(i===s.active,'admission uses serving identity');
    for(let j=0;j<3;j++){
      must(t.lease[j]>=0&&t.lease[j]<=2,'lease bound');
      must(t.lease[j]===0||['active','draining'].includes(t.phase[j]),'live lease retains generation');
      must(t.lease[j]-s.lease[j]===(j===i?(op==='admit'?1:op==='release'?-1:0):0),'lease conservation');
      if(s.phase[j]==='retired')must(t.phase[j]==='retired','retired identity immutable');
      if(s.phase[j]!=='empty')must(s.rev[j]===t.rev[j]&&s.expected[j]===t.expected[j]&&s.rollback[j]===t.rollback[j]&&s.compatible[j]===t.compatible[j],'generation metadata immutable');
    }
  }
  function explore(m){
    const q=[init],seen=new Set([JSON.stringify(init)]),ops=new Set();let count=0,rollbackPublishes=0;
    for(let k=0;k<q.length;k++)for(const e of edges(q[k],m)){
      check(q[k],e);count++;ops.add(e.op);
      if(e.op==='activate'&&q[k].rollback[e.i])rollbackPublishes++;
      const key=JSON.stringify(e.t);if(!seen.has(key)){seen.add(key);q.push(e.t)}
    }
    must(ops.size===9&&rollbackPublishes>0,'transition and rollback coverage');
    return {states:seen.size,transitions:count,rollbackPublications:rollbackPublishes};
  }
  const result=explore();
  const mutants={'incompatible-rollback':'compatible historical revision','failed-publish':'one active identity','stale-publish':'publication compares expected epoch','resurrect':'fresh validated generation','drain-admit':'admission uses serving identity','early-retire':'live lease retains generation'};
  const rejected={};
  for(const [m,reason] of Object.entries(mutants)){let message;try{explore(m)}catch(e){message=e.message}must(message===reason,'unexpected mutation result '+m+': '+message);rejected[m]=message}
  return {...result,rejected};
}
console.log(JSON.stringify(verify()));
