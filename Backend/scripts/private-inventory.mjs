// Read-only owner-operated inventory. No secrets, account IDs or DB IDs in output.
// Only the known dedicated script and DB are inspected. No deployments, writes,
// DNS changes, or Apple requests. This is not a public endpoint.
const account=process.env.CLOUDFLARE_ACCOUNT_ID, id=process.env.CHAINOTHING_D1_ID, token=process.env.CLOUDFLARE_API_TOKEN;
const uuid=/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i,name='chai-nothing';
if(!/^[a-f0-9]{32}$/i.test(account||'')||!uuid.test(id||'')||!token)throw Error('Missing dedicated Cloudflare configuration');
const base='https://api.cloudflare.com/client/v4/accounts/'+account;
async function cf(path){
 const response=await fetch(base+path,{headers:{Authorization:'Bearer '+token,Accept:'application/json'},redirect:'error',signal:AbortSignal.timeout(20000)});
 const data=await response.json();
 if(!response.ok||!data.success)throw Error('Cloudflare inventory HTTP '+response.status+' '+(data.errors||[]).map(x=>x.code).join(','));
 return data.result;
}
const database=await cf('/d1/database/'+id);
if(database.uuid!==id||database.name!==name||!Number.isSafeInteger(database.file_size)||database.file_size<0||database.file_size>50_000_000)throw Error('Dedicated database identity or size mismatch');
const prefix='/workers/scripts/'+name;
const settings=await cf(prefix+'/settings');
if(!Array.isArray(settings.bindings)||settings.bindings.length!==1||settings.bindings[0].type!=='d1'||settings.bindings[0].name!=='DB'||(settings.bindings[0].id??settings.bindings[0].database_id)!==id)throw Error('Unexpected bindings; stop for review');
const result=await cf(prefix+'/deployments');
const latest=result?.deployments?.[0];
const versions=latest?.versions;
if(!Array.isArray(versions)||versions.length!==1||!uuid.test(versions[0].version_id||'')||versions[0].percentage!==100)throw Error('Expected a single 100% deployment; stop for review');
console.log(JSON.stringify({dedicatedDatabase:true,databaseBytes:database.file_size,worker:name,binding:'DB',currentVersion:versions[0].version_id,trafficPercentage:100,readOnly:true},null,2));
