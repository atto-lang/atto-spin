// Host-only mirror and independent mathematical oracle. Not an Atto interpreter.
function branch(l,c,e,m,b){if(l<0n||c<l||e<0n||m<c||b<c||e>m-l)return -1n;let n=l+e;if(n<=c)return c;let a=b-c;if(n>a)return -1n;if(c>m-c)return m>a?a:m;let d=c+c;if(d<n)return n;if(d>a)return a;return d;}
function oracle(l,c,e,m,b){if(l<0n||c<l||e<0n||m<c||b<c)return -1n;let n=l+e;if(n>m)return -1n;if(n<=c)return c;if(c+n>b)return -1n;let p=2n*c;if(p>m)p=m;if(p<n)p=n;return p>b-c?b-c:p;}
let total=0,admitted=0;
for(let l=-1;l<=12;l++)for(let c=-1;c<=12;c++)for(let e=-1;e<=12;e++)for(let m=-1;m<=12;m++)for(let b=-1;b<=24;b++){
  const args=[l,c,e,m,b].map(BigInt);
  const a=branch(...args);
  if(a!==oracle(...args))throw Error("mismatch: "+args.join(","));
  total++; if(a>=0n)admitted++;
}
if(total!==998816||admitted!==50141)throw Error("unexpected census");
console.log(JSON.stringify({total,admitted,rejected:total-admitted}));
