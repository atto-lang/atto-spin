// Host reference model; not an Atto compiler or actual library execution.
function sw(s){return s<0||s>1114111||(s>=55296&&s<=57343)?-1:s<128?1:s<2048?2:s<65536?3:4;}
function w(b){if(b<0||b>255)return -1;if(b===0)return 3;if(b===38)return 5;if(b===60||b===62)return 4;if(b===34)return 6;if(b===39)return 5;return 1;}
function step(u,c,b){const n=w(b);return u<0n||c<u||n<0||BigInt(n)>c-u?-1n:u+BigInt(n);}
let scalar=0,invalid=0;
for(let s=-1;s<=1114112;s++){
 let expected=-1;
 if(s>=0&&s<=1114111&&(s<55296||s>57343))expected=encodeURIComponent(String.fromCodePoint(s)).replace(/%[0-9A-F]{2}/g,"x").length;
 if(sw(s)!==expected)throw Error("scalar mismatch "+s);
 if(expected<0)invalid++;else scalar++;
}
const repl={0:"\ufffd",34:"&quot;",38:"&amp;",39:"&#39;",60:"&lt;",62:"&gt;"};
let count=0;
for(let b=-1;b<=256;b++)for(let u=-1;u<=32;u++)for(let c=-1;c<=32;c++){
 let expectedWidth=b<0||b>255?-1:b===0?3:repl[b]?.length??1;
 let expected=expectedWidth<0||u<0||c<u||u+expectedWidth>c?-1:u+expectedWidth;
 if(step(BigInt(u),BigInt(c),b)!==BigInt(expected))throw Error("step mismatch");
 count++;
}
if(scalar!==1112064||invalid!==2050||count!==298248)throw Error("unexpected census");
console.log(JSON.stringify({scalar,invalid,capacityCases:count}));
