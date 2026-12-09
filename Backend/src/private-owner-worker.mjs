import {timingSafeEqual} from 'node:crypto';
import {makeReviewedPrivateHandler} from './private-reviewed-trust.mjs';

const routes=new Set(['/v1/enrollment/challenge','/v1/enroll','/v1/sync/challenge','/v1/sync','/v1/status']);
const fail=(status,code)=>Response.json({ok:false,code},{status,headers:{'Cache-Control':'no-store'}});
const tokenRE=/^[a-f0-9]{64}$/;
function access(request,env,stamp){
 if(env.PRIVATE_ACCEPTANCE!=='enabled'||!Number.isSafeInteger(stamp))return false;
 const token=env.OWNER_TEST_TOKEN,until=Number(env.OWNER_TEST_UNTIL_MS);
 if(typeof token!=='string'||!tokenRE.test(token)||!Number.isSafeInteger(until)||until<=stamp||until-stamp>86400000)return false;
 const auth=request.headers.get('Authorization')||'';
 if(!/^Bearer [a-f0-9]{64}$/.test(auth))return false;
 return timingSafeEqual(Buffer.from(auth.slice(7),'hex'),Buffer.from(token,'hex'));
}
function policy(env){
 // Explicit allowlist is required even for private legacy acceptance.
 // Absent signed extensions cannot establish a build/category.
 const category=env.OWNER_TEST_CATEGORY,version=env.OWNER_TEST_VERSION;
 if(typeof category!=='string'||!/^\d{1,10}$/.test(category)||Number(category)>4294967295||
    typeof version!=='string'||!/^\d+(?:\.\d+){0,3}$/.test(version))throw Error('Missing private policy');
 return {requireExtensions:false,categories:[Number(category)],versions:[version]};
}
// Separate, opt-in entrypoint. Never imported from public worker.mjs.
// No embedded owner secret, no public routes, no Apple score publication.
// The owner supplies an expiring token outside the app binary.
export function makeOwnerAcceptanceWorker({factory=makeReviewedPrivateHandler,now=Date.now}={}){
 return {async fetch(request,env){
  try{
   const url=new URL(request.url);
   if(!routes.has(url.pathname)||url.search||request.method!=='POST')return fail(404,'not_found');
   if(!env||!access(request,env,now()))return fail(404,'not_found');
   const handler=await factory({db:env.DB,policy:policy(env),now});
   // Recheck expiration after asynchronous trust initialization.
   if(!access(request,env,now()))return fail(404,'not_found');
   return await handler(request);
  }catch{return fail(503,'private_acceptance_unavailable');}
 }};
}
export default makeOwnerAcceptanceWorker();
