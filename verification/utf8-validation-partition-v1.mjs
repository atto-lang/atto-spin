// Abstract strict UTF-8 validation oracle, not execution of the Atto library.
// Intervals preserve all byte predicates of the source-level validator; length <= 4.
function verify(){
  // One representative of each byte interval induced by all lead/continuation
  // predicates in the allocation-string validator and strict UTF-8 grammar.
  const cuts=[0,128,144,160,192,194,224,225,237,238,240,241,244,245,256];
  const reps=cuts.slice(0,-1);
  const must=(ok,msg)=>{if(!ok)throw Error(msg)};
  function valid(bytes,mutant){
    const cont=b=>b>=128&&b<=191;
    let i=0;
    while(i<bytes.length){
      const a=bytes[i],b=bytes[i+1],c=bytes[i+2],d=bytes[i+3],n=bytes.length-i;
      if(a>=0&&a<=127){i++;continue}
      if(a>=194&&a<=223){if(n<2||!cont(b))return false;i+=2;continue}
      if(a>=224&&a<=239){
        if(n<3||!cont(c))return false;
        if(a===224&&(b<160||b>191)&&mutant!=='overlong')return false;
        if(a===237&&(b<128||b>159)&&mutant!=='surrogate')return false;
        if(a!==224&&a!==237&&!cont(b))return false;
        i+=3;continue;
      }
      if(a>=240&&a<=244){
        if(n<4)return false;
        if(a===240&&(b<144||b>191))return false;
        if(a===244&&(b<128||b>143)&&mutant!=='above-max')return false;
        if(a!==240&&a!==244&&!cont(b))return false;
        if(!cont(c)||(!cont(d)&&mutant!=='last-continuation'))return false;
        i+=4;continue;
      }
      return false;
    }
    return true;
  }
  function reference(bytes){
    try{decodeURIComponent(bytes.map(b=>'%'+b.toString(16).padStart(2,'0')).join(''));return true}catch{return false}
  }
  let checked=0,accepted=0;const mutants=['overlong','surrogate','above-max','last-continuation'];const found={};
  function test(bytes){
    const want=reference(bytes);
    must(valid(bytes)===want,'baseline disagreement '+bytes);
    checked++;accepted+=Number(want);
    for(const m of mutants)if(!found[m]&&valid(bytes,m)!==want)found[m]=bytes.slice();
  }
  function walk(prefix,remaining){test(prefix);if(remaining)for(const b of reps)walk([...prefix,b],remaining-1)}
  walk([],4);
  // Extra literal exhaustive short checks, not merely representatives.
  let short=0;
  for(let a=0;a<256;a++){must(valid([a])===reference([a]),'one byte');short++;for(let b=0;b<256;b++){must(valid([a,b])===reference([a,b]),'two bytes');short++}}
  for(const bad of [-1,256,2147483647])for(const seq of [[bad],[194,bad],[224,160,bad],[240,144,128,bad]])must(!valid(seq),'out-of-octet value accepted');
  must(mutants.every(m=>found[m]),'mutation survived');
  return {partition_classes:reps.length,partition_sequences:checked,accepted_partition_sequences:accepted,literal_short_sequences:short,mutants_rejected:found};
}
console.log(JSON.stringify(verify()));
