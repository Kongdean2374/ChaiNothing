// Public endpoints deliberately fail closed until Apple identity and App Attest
// verification, transactional persistence, and publication are implemented.
export default {
  async fetch(request) {
    const url = new URL(request.url);
    if (request.method === 'GET' && url.pathname === '/health') {
      return Response.json({ service: 'ChaiNothing', status: 'development', competition: false },
        { headers: { 'Cache-Control': 'no-store' } });
    }
    if (url.pathname === '/v1/sync' || url.pathname === '/v1/enroll') {
      return Response.json({ error: 'competition_not_enabled' }, { status: 503,
        headers: { 'Cache-Control': 'no-store' } });
    }
    return new Response('Nothing.', { status: 404 });
  }
};
