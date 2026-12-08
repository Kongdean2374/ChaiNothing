const enc=new TextEncoder();
const actions={confirm_fraud:['active','review'],clear_review:['review'],clear_ban:['banned']};
const validInt=n=>Number.isSafeInteger(n)&&n>=0;
const fail=code=>({ok:false,code});
function validScope(scope){return typeof scope==='string'&&/^[a-zA-Z0-9._:-]{1,128}$/.test(scope);}
export function moderationBytes(command,scope){
 if(!validScope(scope)||!command||typeof command.playerId!=='string'||!command.playerId||enc.encode(command.playerId).length>256||
 !validInt(command.expectedVersion)||!Object.hasOwn(actions,command.action)||!actions[command.action].includes(command.expectedStatus)||
 !validInt(command.issuedMs)||!validInt(command.expiresMs)||command.expiresMs<=command.issuedMs||command.expiresMs-command.issuedMs>120000)throw Error('invalid command');
 return enc.encode(JSON.stringify(['chai-nothing-moderation-v1',scope,command.playerId,command.expectedVersion,command.expectedStatus,command.action,command.issuedMs,command.expiresMs]));
}
export async function verifyModerationCommand(command,signature,{scope,publicKey,now}){
 try{
  if(!validInt(now)||now<command.issuedMs||now>=command.expiresMs||!(signature instanceof Uint8Array)||signature.length!==64||
  publicKey?.type!=='public'||publicKey.algorithm.name!=='ECDSA'||publicKey.algorithm.namedCurve!=='P-256')return false;
  return await crypto.subtle.verify({name:'ECDSA',hash:'SHA-256'},publicKey,signature,moderationBytes(command,scope));
 }catch{return false;}
}
// Only called by a trusted internal developer control plane; no public route.
export function makeModerationService({db,scope,publicKey,now=Date.now}){
 if(!db||!validScope(scope)||publicKey?.type!=='public'||publicKey.algorithm.name!=='ECDSA'||publicKey.algorithm.namedCurve!=='P-256')throw Error('Missing trusted developer key');
 return Object.freeze({
  async apply(command,signature){
   // Snapshot caller inputs before async verification to avoid mutation.
   const c=Object.freeze({...command}),sig=signature instanceof Uint8Array?signature.slice():null;
   if(!await verifyModerationCommand(c,sig,{scope,publicKey,now:now()}))return fail('unauthorized');
   try{
    await db.prepare('INSERT INTO moderation_commands VALUES(?,?,?,?,?,?,?)')
     .bind(c.playerId,c.expectedVersion,c.expectedStatus,c.action,c.issuedMs,c.expiresMs,now()).run();
    return {ok:true};
   }catch(e){return fail(String(e).includes('moderation_conflict')?'moderation_conflict':'storage_unavailable');}
  }
 });
}
