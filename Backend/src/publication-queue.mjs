import {publicationPlan} from './achievement-catalog.mjs';
import {randomNonce} from './challenge.mjs';
import {submitAppleJob,publicationJobs} from './apple-publication.mjs';
const fail=code=>({ok:false,code});
const DELAYS=[60000,300000,900000,3600000,14400000];
// A bounded internal tick; never configured by HTTP input or scheduled yet.
// resolvePlayer must provide an independently verified Apple scoped ID.
export function makePublicationQueue({db,config,resolvePlayer,getToken,send=fetch,now=Date.now}){
 if(!db||typeof resolvePlayer!=='function'||typeof getToken!=='function')throw Error('Missing trusted publication configuration');
 return Object.freeze({async tick(playerId){
  if(config?.enabled!==true||config.bundleId!=='cc.chaihome.nothing'||typeof config.preReleased!=='boolean')return fail('disabled');
  if(typeof playerId!=='string'||!playerId||playerId.length>256)return fail('invalid');
  let lease;
  try{
   const player=await db.prepare("SELECT * FROM players WHERE player_id=? AND status='active' AND version>published_version").bind(playerId).first();
   if(!player)return fail('not_pending');
   const plan=publicationPlan(player);if(!plan)return fail('invalid');
   const scopedId=await resolvePlayer(playerId);
   if(typeof scopedId!=='string'||!scopedId||scopedId.length>512)return fail('unmapped');
   const token=await getToken();if(typeof token!=='string'||!token)return fail('disabled');
   const jobs=publicationJobs(plan),stamp=now();
   if(!Number.isSafeInteger(stamp)||stamp<0||stamp>Number.MAX_SAFE_INTEGER-14400000)return fail('server_clock');
   await db.prepare('INSERT INTO publication_state(player_id) VALUES(?) ON CONFLICT(player_id) DO NOTHING').bind(playerId).run();
   lease=randomNonce();
   // Atomic claim checks current version/status, expired lease, retry ceiling,
   // and delay. New versions coalesce unless operator intervention is needed.
   const claim=await db.prepare(`UPDATE publication_state SET
    cursor=CASE WHEN target_version=? THEN cursor ELSE 0 END,
    attempts=CASE WHEN target_version=? THEN attempts+1 ELSE 1 END,
    target_version=?,lease=?,lease_until=?,exposed=1
    WHERE player_id=? AND blocked=0 AND next_ms<=?
    AND (lease IS NULL OR lease_until<=?)
    AND (target_version<>? OR attempts<5)
    AND EXISTS(SELECT 1 FROM players WHERE player_id=? AND status='active' AND version=? AND published_version<version)
    RETURNING cursor,attempts`).bind(player.version,player.version,player.version,lease,stamp+60000,playerId,stamp,stamp,player.version,playerId,player.version).first();
   if(!claim)return fail('busy_or_blocked');
   const job=jobs[claim.cursor];
   // Check again just before send. No way to make remote Apple and D1 atomic.
   const current=await db.prepare("SELECT 1 AS ok FROM players p JOIN publication_state s ON s.player_id=p.player_id WHERE p.player_id=? AND p.status='active' AND p.version=? AND s.lease=? AND s.lease_until>?").bind(playerId,player.version,lease,now()).first();
   if(!job||!current){await db.prepare("UPDATE publication_state SET lease=NULL,lease_until=0 WHERE player_id=? AND lease=?").bind(playerId,lease).run();return fail('stale');}
   const outcome=await submitAppleJob({job,verifiedGamePlayerId:scopedId,config,token,send});
   const finish=now(),success=outcome.ok===true;
   const retryable=outcome.code==='transport'||outcome.status===408||outcome.status===429||outcome.status>=500;
   const blocked=!success&&(!retryable||claim.attempts>=5);
   const complete=success&&claim.cursor+1===jobs.length;
   // Checkpoint and publication version are a D1 transaction. If a ban/new
   // version raced with the request, never mark the old version fully published.
   const checkpoint=db.prepare(`UPDATE publication_state SET cursor=?,attempts=?,next_ms=?,blocked=?,lease=NULL,lease_until=0
    WHERE player_id=? AND lease=? AND target_version=?`)
    .bind(success?claim.cursor+1:claim.cursor,success?0:claim.attempts,success?finish:finish+DELAYS[claim.attempts-1],blocked?1:0,playerId,lease,player.version);
   if(complete){
    const mark=db.prepare(`UPDATE players SET published_version=? WHERE player_id=? AND status='active' AND version=? AND EXISTS(
     SELECT 1 FROM publication_state WHERE player_id=? AND lease=? AND target_version=?)`).bind(player.version,playerId,player.version,playerId,lease,player.version);
    await db.batch([mark,checkpoint]);
   }else await checkpoint.run();
   return success?{ok:true,complete,version:player.version}:{ok:false,code:blocked?'publication_blocked':'retry_scheduled'};
  }catch(e){return fail(String(e).includes('publication_budget_exhausted')?'publication_budget_exhausted':'publication_unavailable');}
 }});
}
