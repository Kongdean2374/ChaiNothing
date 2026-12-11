import {createHash} from 'node:crypto';
import {appleAttestAnchors} from './apple-attest-anchors.mjs';
import {makeGameCenterResolver,makeAppAttestChainVerifier} from './apple-trust.mjs';
import {makePinnedCMSVerifier} from './cms-receipt-verifier.mjs';
import {makeReceiptVerifier} from './app-attest-receipt.mjs';
import {makePrivateCompetitionHandler} from './private-competition.mjs';

// Server-owned configuration only. Exact independently reviewed signer pins
// and Apple Root CA G3 DER are required. No HTTP input or trust-on-first-use.
// This factory is NOT imported by the production Worker.
// Apple publishes this SHA-256 in its official trust-store list.
export const appleReceiptRootG3Pin='63343abfb89a6a03ebb57e9b3f5fa7be7c4f5c756f3017b3a8c488c3653e9179';
export async function makeTrustedPrivateCompetition(options={}){
 if(options.enabled!==true)return makePrivateCompetitionHandler();
 const {gameCenterLeafPins,receiptRootDER,receiptRootPin,receiptSignerPins,receiptIntermediatePins,
  db,appId,environment,policy,now=Date.now,send=fetch}=options;
 if(!(receiptRootDER instanceof Uint8Array)||!receiptRootDER.length||receiptRootDER.length>8192||
    receiptRootPin!==appleReceiptRootG3Pin||
    createHash('sha256').update(receiptRootDER).digest('hex')!==appleReceiptRootG3Pin||
    !Array.isArray(receiptSignerPins)||!receiptSignerPins.length||
    !Array.isArray(gameCenterLeafPins)||!gameCenterLeafPins.length||
    !Array.isArray(receiptIntermediatePins))throw Error('Reviewed Apple trust configuration required');
 const anchors=await appleAttestAnchors();
 const verifyCMS=makePinnedCMSVerifier({rootDER:receiptRootDER,rootPin:receiptRootPin,
  signerPins:receiptSignerPins,intermediatePins:receiptIntermediatePins});
 const verifyChainAndReceipt=makeAppAttestChainVerifier({...anchors,
  verifyReceipt:makeReceiptVerifier({verifyCMS}),now});
 const resolveTrustedAppleKey=makeGameCenterResolver({leafPins:gameCenterLeafPins,now,send});
 return makePrivateCompetitionHandler({enabled:true,db,appId,environment,policy,
  resolveTrustedAppleKey,verifyChainAndReceipt,now,allowLegacyExtensions:options.allowLegacyExtensions===true,diagnosticErrors:options.diagnosticErrors===true});
}
