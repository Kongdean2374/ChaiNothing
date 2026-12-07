// Deliberately small, bounded CBOR subset for App Attest data.
export function decodeCBOR(bytes, offset=0, limit=65536) {
 if(!(bytes instanceof Uint8Array)||bytes.length>limit||!Number.isSafeInteger(offset)||offset<0||offset>=bytes.length)throw Error('CBOR bounds');
 let pos=offset,nodes=0;
 function take(n){if(!Number.isSafeInteger(n)||n<0||n>bytes.length-pos)throw Error('CBOR truncated');const x=bytes.subarray(pos,pos+n);pos+=n;return x;}
 function integer(a){if(a<24)return a;const size=({24:1,25:2,26:4,27:8})[a];if(!size)throw Error('CBOR indefinite/reserved');let n=0;for(const b of take(size)){n=n*256+b;if(!Number.isSafeInteger(n))throw Error('CBOR integer overflow');}if(n<24||(size===2&&n<=255)||(size===4&&n<=65535)||(size===8&&n<=4294967295))throw Error('CBOR noncanonical integer');return n;}
 function read(depth){
  if(depth>12||++nodes>2048)throw Error('CBOR complexity');
  const h=take(1)[0],m=h>>5,a=h&31;
  if(m===7){if(a===20)return false;if(a===21)return true;if(a===22)return null;throw Error('CBOR simple type');}
  if(m===6)throw Error('CBOR tags');
  const n=integer(a);
  if(m===0)return n;
  if(m===1){if(n===Number.MAX_SAFE_INTEGER)throw Error('CBOR integer overflow');return -1-n;}
  if(m===2)return take(n).slice();
  if(m===3)return new TextDecoder('utf-8',{fatal:true}).decode(take(n));
  if(n>256)throw Error('CBOR container too large');
  if(m===4)return Array.from({length:n},()=>read(depth+1));
  if(m===5){const result=new Map();for(let i=0;i<n;i++){const k=read(depth+1);if(typeof k!=='string'&&!Number.isSafeInteger(k))throw Error('CBOR map key');if(result.has(k))throw Error('CBOR duplicate key');result.set(k,read(depth+1));}return result;}
  throw Error('CBOR type');
 }
 const value=read(0);return {value,offset:pos};
}
export function exactCBOR(bytes,limit=65536){
 const decoded=decodeCBOR(bytes,0,limit);
 if(decoded.offset!==bytes.length)throw Error('CBOR trailing data');
 return decoded.value;
}
