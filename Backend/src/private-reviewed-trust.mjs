import {createHash} from 'node:crypto';
import {appleReceiptRootG3Pin,makeTrustedPrivateCompetition} from './competition-trust.mjs';

// Independently observed public Apple documentation receipt (run 48322785177)
// and independently fetched Game Center certificate (run 48279006422).
// PRIVATE acceptance only. These exact pins do not establish revocation status
// or authorize any other certificate. Rotation is a reviewed code change.
export const privateReviewPins=Object.freeze({
 gameCenter:Object.freeze(['aa1ba116e8e552e9085ec9df1c80eb02636a89cf7a4a1c3a4a528053b940b0b7']),
 receiptSigner:Object.freeze(['f545cef6cc2c3fe2eff3d27fc30a613f555dbcba9de2c764d7dbda443d08cfc7']),
 receiptIntermediate:Object.freeze(['c0d8efbea821079d1b8a98e1198bfcc669331fa7a9c14f09b969f0af08ce4a43'])
});
const rootURL='https://www.apple.com/certificateauthority/AppleRootCA-G3.cer';
export async function loadPrivateReceiptRoot(send=fetch){
 const r=await send(rootURL,{redirect:'manual',signal:AbortSignal.timeout(5000)});
 if(!r.ok||!r.body)throw Error('Apple receipt root unavailable');
 const reader=r.body.getReader(),chunks=[];let bytes=0;
 try{
  for(;;){const {done,value}=await reader.read();if(done)break;bytes+=value.length;if(bytes>8192)throw Error('Apple root size');chunks.push(value);}
 }finally{await reader.cancel().catch(()=>{});}
 const root=Buffer.concat(chunks);
 if(!bytes||createHash('sha256').update(root).digest('hex')!==appleReceiptRootG3Pin)throw Error('Apple receipt root pin mismatch');
 return root;
}
export async function makeReviewedPrivateHandler({db,policy,now=Date.now,send=fetch}){
 const root=await loadPrivateReceiptRoot(send);
 return makeTrustedPrivateCompetition({enabled:true,db,appId:'D2VU5V6WFF.cc.chaihome.nothing',environment:'production',
  policy,allowLegacyExtensions:true,diagnosticErrors:true,now,send,receiptRootDER:root,receiptRootPin:appleReceiptRootG3Pin,
  gameCenterLeafPins:privateReviewPins.gameCenter,receiptSignerPins:privateReviewPins.receiptSigner,
  receiptIntermediatePins:privateReviewPins.receiptIntermediate});
}
