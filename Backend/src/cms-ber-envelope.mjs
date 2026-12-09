// Narrow CMS BER envelope decoder. Only unsigned transport wrappers and
// encapsulated OCTET STRING fragments may use indefinite lengths. Certificate,
// digest-algorithm and signer-info bytes are preserved exactly for strict DER
// parsing and cryptographic verification. No general BER-to-DER conversion.
export function normalizeCMSReceipt(input){
 if(!(input instanceof Uint8Array)||!input.length||input.length>32768)throw Error('CMS bounds');
 const b=Buffer.from(input);let p=0,nodes=0;
 function header(tag,limit,indef=false){
  if(++nodes>256||p+2>limit||b[p++]!==tag)throw Error('CMS tag/bounds');
  let n=b[p++];
  if(n===128){if(!indef||!(tag&32))throw Error('CMS indefinite primitive/signed data');return null;}
  if(n&128){const k=n&127;if(k<1||k>3||p+k>limit||b[p]===0)throw Error('CMS length');n=0;for(let i=0;i<k;i++)n=n*256+b[p++];if(n<128)throw Error('CMS nonminimal length');}
  if(p+n>limit)throw Error('CMS truncated');return p+n;
 }
 function wrap(tag,limit,read){
  const end=header(tag,limit,true),cap=end??limit;
  const result=read(cap,end===null);
  if(end===null){if(p+2>limit||b[p]!==0||b[p+1]!==0)throw Error('CMS missing EOC');p+=2;}
  else if(p!==end)throw Error('CMS trailing field');
  return result;
 }
 function raw(tag,limit){
  const start=p,end=header(tag,limit);p=end;return b.subarray(start,end);
 }
 function done(limit,indef){return indef?p+2<=limit&&b[p]===0&&b[p+1]===0:p===limit;}
 function tlv(tag,parts){
  const value=Buffer.concat(parts),n=value.length;
  if(n>32768)throw Error('CMS output bounds');
  const size=n<128?Buffer.of(n):n<256?Buffer.of(129,n):Buffer.of(130,n>>8,n&255);
  return Buffer.concat([Buffer.of(tag),size,value]);
 }
 const octets=[];let octetBytes=0;
 function octet(limit,depth=0){
  if(depth>8)throw Error('CMS octet nesting');
  if(b[p]===4){
   const end=header(4,limit),chunk=b.subarray(p,end);p=end;
   octetBytes+=chunk.length;if(octetBytes>16384||octets.length>=128)throw Error('CMS payload bounds');
   octets.push(chunk);return;
  }
  wrap(36,limit,(cap,indef)=>{while(!done(cap,indef))octet(cap,depth+1);});
 }
 const result=wrap(48,b.length,cap=>{
  const type=raw(6,cap);
  const signed=wrap(160,cap,l=>wrap(48,l,s=>{
   const version=raw(2,s),digests=raw(49,s);
   const content=wrap(48,s,c=>{
    const contentType=raw(6,c);
    wrap(160,c,e=>octet(e));
    return tlv(48,[contentType,tlv(160,[tlv(4,octets)])]);
   });
   const certificates=wrap(160,s,(c,indef)=>{
    const certs=[];while(!done(c,indef)){if(certs.length>=4)throw Error('CMS cert count');certs.push(raw(48,c));}
    return tlv(160,certs);
   });
   const signers=raw(49,s);
   return tlv(48,[version,digests,content,certificates,signers]);
  }));
  return tlv(48,[type,tlv(160,[signed])]);
 });
 if(p!==b.length||result.length>32768)throw Error('CMS trailing/size');
 return result;
}
