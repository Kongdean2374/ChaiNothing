import {makeOwnerAcceptanceWorker} from './private-owner-worker.mjs';
import {makeReviewedPrivateHandler} from './private-reviewed-trust.mjs';
import {ownerDatabase} from './owner-database.mjs';
const owner=makeOwnerAcceptanceWorker({factory:({db,...options})=>makeReviewedPrivateHandler({db:ownerDatabase(db),...options})});
const ownerRoutes=new Set(['/owner-test/v1/enrollment/challenge','/owner-test/v1/enroll','/owner-test/v1/sync/challenge','/owner-test/v1/sync','/owner-test/v1/status']);
// Public endpoints deliberately fail closed until Apple identity and App Attest
// verification, transactional persistence, and publication are implemented.
export default {
  async fetch(request,env) {
    const url = new URL(request.url);
    if(ownerRoutes.has(url.pathname)){
      if(env?.PRIVATE_ACCEPTANCE!=='enabled')return new Response('Nothing.',{status:404,headers:{'Cache-Control':'no-store'}});
      url.pathname=url.pathname.slice('/owner-test'.length);
      return owner.fetch(new Request(url,request),env);
    }
    if (request.method === 'GET' && url.pathname === '/health') {
      return Response.json({ service: 'ChaiNothing', status: 'development', competition: false },
        { headers: { 'Cache-Control': 'no-store' } });
    }
    if (['/v1/sync','/v1/enroll','/v1/sync/challenge','/v1/enrollment/challenge','/v1/status'].includes(url.pathname)) {
      return Response.json({ error: 'competition_not_enabled' }, { status: 503,
        headers: { 'Cache-Control': 'no-store' } });
    }
    return new Response('Nothing.', { status: 404 });
  }
};
