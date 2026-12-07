import {createPrivateKey,sign} from 'node:crypto';
const BASE='https://api.appstoreconnect.apple.com', BUNDLE='cc.chaihome.nothing';
const mode=process.argv[2]||'plan';
if(!['plan','apply'].includes(mode))throw Error('Invalid mode');
const targets=[...([33,70,170,330,690].map(price=>({id:'nothing.tip.'+price,price,type:'CONSUMABLE'}))),{id:'nothing.lifetime',price:100,type:'NON_CONSUMABLE'},{id:'nothing.monthly',price:10,period:'ONE_MONTH'},{id:'nothing.yearly',price:50,period:'ONE_YEAR'}];
const enc=encodeURIComponent,link=(type,id)=>({type,id}),rel=(type,id)=>({data:link(type,id)}),many=(type,ids)=>({data:ids.map(id=>link(type,id))});
let key;
function jwt(){key??=createPrivateKey(process.env.ASC_PRIVATE_KEY||'');const kid=process.env.ASC_KEY_ID,iss=process.env.ASC_ISSUER_ID;if(!kid||!iss)throw Error('Missing credentials');const now=Math.floor(Date.now()/1000),b=o=>Buffer.from(JSON.stringify(o)).toString('base64url'),msg=b({alg:'ES256',kid,typ:'JWT'})+'.'+b({iss,iat:now,exp:now+300,aud:'appstoreconnect-v1'});return msg+'.'+sign('sha256',Buffer.from(msg),{key,dsaEncoding:'ieee-p1363'}).toString('base64url');}
async function api(method,path,data,optional=false){
 const url=new URL(path,BASE);if(url.origin!==BASE||url.username||url.password||!/^\/v[12]\//.test(url.pathname))throw Error('Unsafe API destination');
 if(method!=='GET'&&mode!=='apply')throw Error('Writes disabled');
 for(let i=0;i<5;i++){
 const r=await fetch(url,{method,redirect:'error',headers:{Authorization:'Bearer '+jwt(),'Content-Type':'application/json'},body:data?JSON.stringify(data):undefined,signal:AbortSignal.timeout(30000)});
 if(optional&&method==='GET'&&r.status===404)return null;
 if(r.status===429&&i<4){await new Promise(x=>setTimeout(x,Math.min(60000,Math.max(2000*(i+1),Number(r.headers.get('retry-after')||0)*1000||0))));continue;}
 if(!r.ok){const j=await r.json().catch(()=>({}));throw Error(method+' '+url.pathname+' HTTP '+r.status+' '+(j.errors||[]).map(e=>[e.code,e.source?.pointer].filter(Boolean).join(' ').replace(/[^A-Za-z0-9_./ -]/g,'')).join(','));}
 return r.status===204?null:r.json();
 }throw Error('Rate limit');
}
async function list(path){let next=path,out=[];for(let i=0;next&&i<100;i++){const j=await api('GET',next);if(!Array.isArray(j.data))throw Error('Invalid collection');out.push(...j.data);next=j.links?.next;}if(next)throw Error('Pagination limit');return out;}
const lines=[],errors=[];
function report(s){lines.push(s);console.log(s);}
const territory=x=>x.relationships?.territory?.data?.id;
const point=(x,kind)=>x.relationships?.[kind]?.data?.id;
const editable=x=>['MISSING_METADATA','READY_TO_SUBMIT','DEVELOPER_ACTION_NEEDED'].includes(x.attributes?.state);
async function exact(path,price){
 const points=await list(path+'?filter%5Bterritory%5D=TWN&include=territory&limit=200');
 const matches=points.filter(x=>Number(x.attributes?.customerPrice)===price&&territory(x)==='TWN');
 if(matches.length!==1)throw Error('Expected exactly one Taiwan price point for '+price+'; got '+matches.length);
 return matches[0];
}
async function availability(p){
 const sub=!!p.period;
 const kind=sub?'subscriptionPlanAvailabilities':'inAppPurchaseAvailabilities';
 let a;
 if(sub){
  const plans=await list(p.path+'/planAvailabilities?limit=100');
  if(plans.some(x=>x.attributes?.planType!=='UPFRONT'))throw Error('Unexpected payment plan; preserve');
  if(plans.length>1)throw Error('Multiple upfront plans; preserve');
  a=plans[0];
 }else a=(await api('GET',p.path+'/inAppPurchaseAvailability',undefined,true))?.data;
 const current=a?await list('/v1/'+kind+'/'+enc(a.id)+'/availableTerritories?limit=200'):[];
 return {a,current:current.map(x=>x.id),kind};
}
async function configureAvailability(p){
 const old=await availability(p);
 const extra=old.current.filter(t=>!p.regions.includes(t));
 if(extra.length)throw Error('Existing availability outside plan; preserve');
 const same=old.current.length===p.regions.length&&p.regions.every(t=>old.current.includes(t));
 if(!same){
  if(p.period&&old.a)await api('PATCH','/v1/subscriptionPlanAvailabilities/'+enc(old.a.id)+'/relationships/availableTerritories',many('territories',p.regions));
  else {
   const parent=p.period?'subscription':'inAppPurchase',type=p.period?'subscriptions':'inAppPurchases';
   await api('POST','/v1/'+old.kind,{data:{type:old.kind,attributes:{availableInNewTerritories:true,...(p.period?{planType:'UPFRONT'}:{})},relationships:{[parent]:rel(type,p.item.id),availableTerritories:many('territories',p.regions)}}});
  }
 }
 const actual=await availability(p);
 if(actual.current.length!==p.regions.length||!p.regions.every(t=>actual.current.includes(t)))throw Error('Availability readback mismatch');
 report(p.id+' availability verified '+actual.current.length+'/'+p.regions.length);
}
async function inspect(p,all){
 p.av=await availability(p);
 if(p.period){
  const base=await exact(p.path+'/pricePoints',p.price);
  const equal=await list('/v1/subscriptionPricePoints/'+enc(base.id)+'/equalizations?include=territory&limit=200');
  const map=new Map([[ 'TWN',base.id ]]);
  for(const x of equal){const t=territory(x);if(!t)throw Error('Equalization missing territory');if(t==='TWN')continue;if(map.has(t)&&map.get(t)!==x.id)throw Error('Ambiguous equalization '+t);map.set(t,x.id);}
  p.prices=map;p.regions=all.filter(t=>map.has(t));
  const missing=all.filter(t=>!map.has(t));if(missing.length)report(p.id+' unsupported equalizations: '+missing.join(', '));
  p.existing=await list(p.path+'/prices?include=territory,subscriptionPricePoint&limit=200');
  for(const x of p.existing){const t=territory(x),v=point(x,'subscriptionPricePoint');if(x.attributes?.planType&&x.attributes.planType!=='UPFRONT'||!t||!v||!map.has(t)||map.get(t)!==v||x.attributes?.startDate&&x.attributes.startDate>new Date().toISOString().slice(0,10))throw Error('Existing price differs or scheduled; preserve '+(t||'unknown'));}
  p.done=new Set(p.existing.map(territory));report(p.id+' NT$'+p.price+'; '+p.done.size+'/'+p.regions.length+' equalized regions priced');
 }else{
  p.base=await exact(p.path+'/pricePoints',p.price);
  const schedule=(await api('GET',p.path+'/iapPriceSchedule',undefined,true))?.data;
  p.schedule=schedule;
  if(schedule){
   const base=(await api('GET','/v1/inAppPurchasePriceSchedules/'+enc(schedule.id)+'/baseTerritory')).data;
   const manual=await list('/v1/inAppPurchasePriceSchedules/'+enc(schedule.id)+'/manualPrices?include=territory,inAppPurchasePricePoint&limit=200');
   if(base?.id!=='TWN'||manual.length!==1||territory(manual[0])!=='TWN'||point(manual[0],'inAppPurchasePricePoint')!==p.base.id||manual[0].attributes?.endDate||manual[0].attributes?.startDate&&manual[0].attributes.startDate>new Date().toISOString().slice(0,10))throw Error('Existing schedule differs; preserve');
  }
  p.regions=all;report(p.id+' NT$'+p.price+'; Taiwan base schedule '+(schedule?'verified':'missing'));
 }
 const extra=p.av.current.filter(t=>!p.regions.includes(t));if(extra.length)throw Error('Existing availability includes territories outside price plan');
 report(p.id+' available '+p.av.current.length+'/'+p.regions.length+' territories');
}
async function apply(p){
 if(p.period){
  await configureAvailability(p);
  for(const t of p.regions){
   if(p.done.has(t))continue;
   await api('POST','/v1/subscriptionPrices',{data:{type:'subscriptionPrices',attributes:{startDate:null,planType:'UPFRONT'},relationships:{subscription:rel('subscriptions',p.item.id),subscriptionPricePoint:rel('subscriptionPricePoints',p.prices.get(t))}}});
   p.done.add(t);
  }
  const actual=await list(p.path+'/prices?include=territory,subscriptionPricePoint&limit=200');
  if(actual.some(x=>x.attributes?.planType&&x.attributes.planType!=='UPFRONT'))throw Error('Unexpected plan type in price readback');
  const map=new Map(actual.map(x=>[territory(x),point(x,'subscriptionPricePoint')]));
  if(!p.regions.every(t=>map.get(t)===p.prices.get(t)))throw Error('Subscription price readback mismatch');
 }else{
  if(!p.schedule){
   const inline='${price1}';
   await api('POST','/v1/inAppPurchasePriceSchedules',{data:{type:'inAppPurchasePriceSchedules',relationships:{inAppPurchase:rel('inAppPurchases',p.item.id),baseTerritory:rel('territories','TWN'),manualPrices:many('inAppPurchasePrices',[inline])}},included:[{type:'inAppPurchasePrices',id:inline,attributes:{startDate:null},relationships:{inAppPurchaseV2:rel('inAppPurchases',p.item.id),inAppPurchasePricePoint:rel('inAppPurchasePricePoints',p.base.id)}}]});
  }
  const schedule=(await api('GET',p.path+'/iapPriceSchedule')).data;
  const base=(await api('GET','/v1/inAppPurchasePriceSchedules/'+enc(schedule.id)+'/baseTerritory')).data;
  const manual=await list('/v1/inAppPurchasePriceSchedules/'+enc(schedule.id)+'/manualPrices?include=territory,inAppPurchasePricePoint&limit=200');
  if(base?.id!=='TWN'||!manual.some(x=>territory(x)==='TWN'&&point(x,'inAppPurchasePricePoint')===p.base.id))throw Error('IAP price readback mismatch');
 }
 report(p.id+' pricing verified');
 if(!p.period)await configureAvailability(p);
}
async function main(){
 const apps=await list('/v1/apps?filter%5BbundleId%5D='+enc(BUNDLE)+'&limit=10');
 if(apps.length!==1||apps[0].attributes?.bundleId!==BUNDLE)throw Error('Exact app not found');
 const app=apps[0].id;report('Target confirmed: '+BUNDLE);
 const items=await list('/v1/apps/'+enc(app)+'/inAppPurchasesV2?limit=100');
 const groups=(await list('/v1/apps/'+enc(app)+'/subscriptionGroups?limit=100')).filter(g=>g.attributes?.referenceName==='Nothing+');
 if(groups.length!==1)throw Error('Expected one Nothing+ group');
 const subs=await list('/v1/subscriptionGroups/'+enc(groups[0].id)+'/subscriptions?limit=100');
 const all=[...new Set((await list('/v1/territories?limit=200')).map(t=>t.id))].sort();
 if(!all.includes('TWN')||all.length<100)throw Error('Incomplete territory list');
 report('Apple territories: '+all.length);
 for(const p of targets){
  const matches=(p.period?subs:items).filter(x=>x.attributes?.productId===p.id);
  if(matches.length!==1||!editable(matches[0]))throw Error('Missing or noneditable product '+p.id);
  p.item=matches[0];if(p.period?p.item.attributes.subscriptionPeriod!==p.period:p.item.attributes.inAppPurchaseType!==p.type)throw Error('Product type mismatch '+p.id);
  p.path=(p.period?'/v1/subscriptions/':'/v2/inAppPurchases/')+enc(p.item.id);
 }
 // Every product must pass preflight before any writes.
 for(const p of targets){try{await inspect(p,all);}catch(e){errors.push(p.id+' preflight: '+e.message);}}
 if(errors.length)throw Error('Preflight failed; no writes performed');
 if(mode==='apply')for(const p of targets){try{await apply(p);}catch(e){errors.push(p.id+' apply: '+e.message);}}
 report('No app release, review submission, or other app changes.');
 if(errors.length)throw Error('Some products incomplete');
 report(mode==='plan'?'Plan complete: 8/8 checked; no writes':'Pricing and availability verified for 8/8 products');
}
try{await main();}catch(e){errors.push(e.message);process.exitCode=1;}finally{
 for(const e of errors)console.error(e);
 if(process.env.GITHUB_STEP_SUMMARY){const {appendFile}=await import('node:fs/promises');await appendFile(process.env.GITHUB_STEP_SUMMARY,'# ChaiNothing pricing '+mode+'\n\n'+[...lines,...errors.map(e=>'ERROR: '+e)].map(s=>'- '+s).join('\n')+'\n');}
}
