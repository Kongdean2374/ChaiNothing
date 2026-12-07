import {createPrivateKey,sign} from 'node:crypto';
const BASE='https://api.appstoreconnect.apple.com', BUNDLE='cc.chaihome.nothing';
const mode=process.argv[2]||'plan';
if(!['plan','draft'].includes(mode))throw Error('Invalid mode');
const products=[33,70,170,330,690].map(price=>({id:'nothing.tip.'+price,name:'Nothing '+price,type:'CONSUMABLE',price,display:'Nothing',zh:'自願支持開發者，不提供額外遊戲功能。',en:'Optional tip. No extra gameplay features.'}));
products.push({id:'nothing.lifetime',name:'Nothing+ Lifetime',type:'NON_CONSUMABLE',price:100,display:'Nothing+ Lifetime',zh:'永久解鎖外觀、色彩及字型自訂。',en:'Unlock colors and fonts permanently.'});
const subscriptions=[{id:'nothing.monthly',name:'Nothing+ Monthly',period:'ONE_MONTH',price:10,zhName:'Nothing+ 月費',enName:'Nothing+ Monthly'},{id:'nothing.yearly',name:'Nothing+ Yearly',period:'ONE_YEAR',price:50,zhName:'Nothing+ 年費',enName:'Nothing+ Yearly'}];
let key;
function jwt(){key??=createPrivateKey(process.env.ASC_PRIVATE_KEY||'');const kid=process.env.ASC_KEY_ID,iss=process.env.ASC_ISSUER_ID;if(!kid||!iss)throw Error('Missing credentials');const now=Math.floor(Date.now()/1000),b=o=>Buffer.from(JSON.stringify(o)).toString('base64url'),msg=b({alg:'ES256',kid,typ:'JWT'})+'.'+b({iss,iat:now,exp:now+300,aud:'appstoreconnect-v1'});return msg+'.'+sign('sha256',Buffer.from(msg),{key,dsaEncoding:'ieee-p1363'}).toString('base64url');}
const enc=encodeURIComponent,rel=(type,id)=>({data:{type,id}}),body=(type,attributes,relationships)=>({data:{type,attributes,relationships}});
async function api(method,path,data){
 const url=new URL(path,BASE);if(url.origin!==BASE||url.username||url.password||!/^\/v[12]\//.test(url.pathname))throw Error('Unsafe destination');
 if(method!=='GET'&&mode!=='draft')throw Error('Writes disabled');
 for(let i=0;i<4;i++){
 const r=await fetch(url,{method,redirect:'error',headers:{Authorization:'Bearer '+jwt(),'Content-Type':'application/json'},body:data?JSON.stringify(data):undefined,signal:AbortSignal.timeout(30000)});
 if(r.status===429&&i<3){await new Promise(x=>setTimeout(x,2000*(i+1)));continue;}
 if(!r.ok){const j=await r.json().catch(()=>({}));throw Error(method+' '+url.pathname+' HTTP '+r.status+' '+(j.errors||[]).map(e=>[e.code,e.source?.pointer].filter(Boolean).join(' ').replace(/[^A-Za-z0-9_./ -]/g,'')).join(','));}
 return r.status===204?null:r.json();
 }
 throw Error('Rate limit');
}
async function list(path){let next=path,out=[];for(let i=0;next&&i<100;i++){const j=await api('GET',next);if(!Array.isArray(j.data))throw Error('Invalid list');out.push(...j.data);next=j.links?.next;}if(next)throw Error('Pagination limit');return out;}
const summary=[],errors=[];
function report(s){summary.push(s);console.log(s);}
async function attempt(label,fn){try{return await fn();}catch(e){const s=label+': '+e.message;errors.push(s);console.error(s);}}
async function locs(path,type,parentName,parentType,parentId,desired){
 const current=await list(path);
 for(const d of desired){
 const found=current.find(x=>x.attributes?.locale===d.locale);
 if(found){if(Object.entries(d).some(([k,v])=>found.attributes?.[k]!==v))report(parentId+' '+d.locale+' existing metadata differs; preserved');continue;}
 if(mode==='draft')await api('POST','/v2/'+type,body(type,d,{[parentName]:rel(parentType,parentId)}));
 report(parentId+' '+d.locale+' '+(mode==='draft'?'created':'missing'));
 }
}
async function versionLocs(parentPath,parentType,parentName,parentId,versionType,locType,desired){
 const versions=await list(parentPath+'/versions?limit=100');
 const drafts=versions.filter(v=>v.attributes?.state==='PREPARE_FOR_SUBMISSION');
 if(drafts.length>1)throw Error('Multiple editable versions; stop');
 if(!drafts.length&&versions.length)throw Error('Existing noneditable version; manual review required');
 let draft=drafts[0];
 if(!draft)draft=(await api('POST','/v1/'+versionType,{data:{type:versionType,relationships:{[parentName]:rel(parentType,parentId)}}})).data;
 if(!draft?.id||draft.attributes?.state!=='PREPARE_FOR_SUBMISSION')throw Error('No editable version');
 await locs('/v1/'+versionType+'/'+enc(draft.id)+'/localizations?limit=50',locType,'version',versionType,draft.id,desired);
 const verified=await list('/v1/'+versionType+'/'+enc(draft.id)+'/localizations?limit=50');
 if(!desired.every(d=>verified.some(l=>l.attributes?.locale===d.locale)))throw Error('Missing localized metadata');
 report(parentId+' draft localizations verified '+desired.length+'/'+desired.length);
}
async function pricePoints(path,target){
 const p=await list(path);
 const prices=[...new Set(p.map(x=>Number(x.attributes?.customerPrice)).filter(Number.isFinite))].sort((a,b)=>a-b);
 const nearby=prices.slice().sort((a,b)=>Math.abs(a-target)-Math.abs(b-target)||a-b).slice(0,5).sort((a,b)=>a-b);
 return prices.includes(target)?'exact TWD '+target:'TWD '+target+' unavailable; nearby '+nearby.join(', ');
}
async function main(){
 const apps=await list('/v1/apps?filter%5BbundleId%5D='+enc(BUNDLE)+'&limit=10');
 if(apps.length!==1||apps[0].attributes?.bundleId!==BUNDLE)throw Error('Exact app not found');
 const app=apps[0].id;report('Target confirmed: '+BUNDLE);
 const purchases=await list('/v1/apps/'+enc(app)+'/inAppPurchasesV2?limit=100');
 const groups=await list('/v1/apps/'+enc(app)+'/subscriptionGroups?limit=100');
 const matched=groups.filter(g=>g.attributes?.referenceName==='Nothing+');
 if(matched.length>1)throw Error('Ambiguous subscription group');
 let group=matched[0];
 const existingSubs=group?await list('/v1/subscriptionGroups/'+enc(group.id)+'/subscriptions?limit=100'):[];
 for(const p of products){
 const matches=purchases.filter(x=>x.attributes?.productId===p.id);
 if(matches.length>1||matches.some(x=>x.attributes?.inAppPurchaseType!==p.type))throw Error('Conflicting product '+p.id);
 }
 for(const s of subscriptions){
 const matches=existingSubs.filter(x=>x.attributes?.productId===s.id);
 if(matches.length>1||matches.some(x=>x.attributes?.subscriptionPeriod&&x.attributes.subscriptionPeriod!==s.period&&!['MISSING_METADATA','READY_TO_SUBMIT','DEVELOPER_ACTION_NEEDED'].includes(x.attributes?.state)))throw Error('Conflicting subscription '+s.id);
 }
 for(const p of products)await attempt(p.id,async()=>{
 let item=purchases.find(x=>x.attributes?.productId===p.id);
 report(p.id+' '+(item?'exists':'missing')+'; target NT$'+p.price);
 if(!item&&mode==='draft')item=(await api('POST','/v2/inAppPurchases',body('inAppPurchases',{name:p.name,productId:p.id,inAppPurchaseType:p.type},{app:rel('apps',app)}))).data;
 if(!item)return;
 const id=enc(item.id);
 if(mode==='draft')await attempt(p.id+' localization',()=>versionLocs('/v2/inAppPurchases/'+id,'inAppPurchases','inAppPurchase',item.id,'inAppPurchaseVersions','inAppPurchaseLocalizations',[{locale:'zh-Hant',name:p.type==='CONSUMABLE'?'Nothing':'Nothing+ 永久版',description:p.zh},{locale:'en-US',name:p.display,description:p.en}]));
 await attempt(p.id+' price lookup',async()=>report(p.id+' '+await pricePoints('/v2/inAppPurchases/'+id+'/pricePoints?filter%5Bterritory%5D=TWN&limit=200',p.price)));
 });
 report('Nothing+ group '+(group?'exists':'missing'));
 if(!group&&mode==='draft')group=await attempt('Nothing+ group',async()=>(await api('POST','/v1/subscriptionGroups',body('subscriptionGroups',{referenceName:'Nothing+'},{app:rel('apps',app)}))).data);
 if(group&&mode==='draft')await attempt('group localization',()=>versionLocs('/v1/subscriptionGroups/'+enc(group.id),'subscriptionGroups','subscriptionGroup',group.id,'subscriptionGroupVersions','subscriptionGroupLocalizations',[{locale:'zh-Hant',name:'Nothing+'},{locale:'en-US',name:'Nothing+'}]));
 for(const s of subscriptions)await attempt(s.id,async()=>{
 let sub=existingSubs.find(x=>x.attributes?.productId===s.id);
 report(s.id+' '+(sub?'exists':'missing')+'; target NT$'+s.price);
 if(!sub&&group&&mode==='draft')sub=(await api('POST','/v1/subscriptions',body('subscriptions',{name:s.name,productId:s.id},{group:rel('subscriptionGroups',group.id)}))).data;
 if(!sub)return;
 const id=enc(sub.id);
 if(mode==='draft'){
  await attempt(s.id+' period/level',async()=>{
   if(existingSubs.some(x=>x.id===sub.id)&&sub.attributes?.state&&!['MISSING_METADATA','READY_TO_SUBMIT','DEVELOPER_ACTION_NEEDED'].includes(sub.attributes.state))throw Error('Existing subscription is not an editable draft');
   const current=(await api('GET','/v1/subscriptions/'+id)).data;
   report(s.id+' current period '+(current.attributes?.subscriptionPeriod||'unset')+'; level '+(current.attributes?.groupLevel??'unset'));
   if(!['MISSING_METADATA','READY_TO_SUBMIT','DEVELOPER_ACTION_NEEDED'].includes(current.attributes?.state))throw Error('Subscription is not an editable draft');
   for(const [field,value] of Object.entries({subscriptionPeriod:s.period,groupLevel:1})){
    if(current.attributes?.[field]===value)continue;
    await attempt(s.id+' '+field,async()=>{
     await api('PATCH','/v1/subscriptions/'+id,{data:{type:'subscriptions',id:sub.id,attributes:{[field]:value}}});
     const verified=(await api('GET','/v1/subscriptions/'+id)).data;
     if(verified.attributes?.[field]!==value)throw Error('Readback mismatch');
     report(s.id+' '+field+' verified '+value);
    });
   }
  });
 }
 if(mode==='draft')await attempt(s.id+' localization',()=>versionLocs('/v1/subscriptions/'+id,'subscriptions','subscription',sub.id,'subscriptionVersions','subscriptionLocalizations',[{locale:'zh-Hant',name:s.zhName,description:'訂閱期間解鎖色彩及字型自訂。'},{locale:'en-US',name:s.enName,description:'Customize colors and fonts while subscribed.'}]));
 await attempt(s.id+' price lookup',async()=>report(s.id+' '+await pricePoints('/v1/subscriptions/'+id+'/pricePoints?filter%5Bterritory%5D=TWN&limit=200',s.price)));
 });
 if(mode==='draft'){
 const actual=await list('/v1/apps/'+enc(app)+'/inAppPurchasesV2?limit=100');
 const actualSubs=group?await list('/v1/subscriptionGroups/'+enc(group.id)+'/subscriptions?limit=100'):[];
 let n=0;
 for(const p of products)if(actual.some(x=>x.attributes?.productId===p.id&&x.attributes?.inAppPurchaseType===p.type))n++;
 for(const p of subscriptions){const x=actualSubs.find(x=>x.attributes?.productId===p.id);if(x?.attributes?.subscriptionPeriod===p.period&&x?.attributes?.groupLevel===1){n++;report(p.id+' final duration and level verified');}else errors.push(p.id+' final duration/level mismatch');}
 report('Verified product definitions '+n+'/8');
 if(n!==8)errors.push('Product definitions incomplete');
 }
 report('No pricing, availability, review submission or live sale changes made.');
 if(process.env.GITHUB_STEP_SUMMARY){const {appendFile}=await import('node:fs/promises');await appendFile(process.env.GITHUB_STEP_SUMMARY,'# ChaiNothing IAP '+mode+'\n\n'+[...summary,...errors.map(s=>'ERROR: '+s)].map(s=>'- '+s).join('\n')+'\n');}
 if(errors.length)throw Error(errors.length+' issue(s); see summary');
}
main().catch(e=>{console.error('Stopped: '+e.message);process.exitCode=1;});
