import { createPrivateKey, sign } from 'node:crypto';
import { deflateSync } from 'node:zlib';
import { achievements } from '../Backend/src/achievement-catalog.mjs';

const BASE = 'https://api.appstoreconnect.apple.com';
const BUNDLE = 'cc.chaihome.nothing';
const mode = process.argv[2] || 'plan';
if (!['plan','apply'].includes(mode)) throw Error('Invalid mode');
const names = [
 ['毫無意義的開始','A Meaningless Beginning'],
 ['十分無聊','Ten Minutes of Nothing'],
 ['半小時消失了','Half an Hour Gone'],
 ['一小時的虛無','An Hour of Nothing'],
 ['十小時毫無成果','Ten Hours, Zero Results'],
 ['人生少了一天','A Day Gone'],
 ['百小時的虛無','A Hundred Hours of Nothing'],
 ['五百小時沒有進展','500 Hours, Zero Progress'],
 ['千小時的虛無','A Thousand Hours of Nothing'],
 ['虛無本身','Nothing Itself'],
 ['第一次戳戳','First Poke'],
 ['再戳九下','Nine More Pokes'],
 ['百次毫無變化','A Hundred Pokes'],
 ['手指開始上班','Finger at Work'],
 ['你真的很閒','Ten Thousand Pokes'],
 ['毫無意義的毅力','Meaningless Persistence'],
 ['十萬次的虛無','A Hundred Thousand Pokes'],
 ['手指的職業生涯','A Finger Career'],
 ['百萬次什麼都沒有','A Million Pokes'],
 ['戳戳之神','God of Pokes']
];
function localizations(a,i) {
 const time=a.metric==='seconds', n=a.threshold;
 const unit=time?(n<3600?'分鐘':'小時'):'次';
 const count=time?(n<3600?n/60:n/3600):n;
 const enUnit=time?(n<3600?'minute':'hour'):'time';
 return [
  {locale:'zh-Hant',name:names[i][0],beforeEarnedDescription:time?'累計浪費 '+count+' '+unit+'。':'累計戳戳 '+count+' 次。',afterEarnedDescription:'你做到了。除此之外，什麼都沒有。'},
  {locale:'en-US',name:names[i][1],beforeEarnedDescription:(time?'Waste ':'Poke ')+count+' '+enUnit+(count===1?'':'s')+'.',afterEarnedDescription:'You did it. Nothing else happened.'}
 ];
}
const wanted=achievements.map((a,i)=>({ ...a,referenceName:a.metric==='seconds'?'Time Wasted '+a.threshold+' Seconds':'Total Pokes '+a.threshold,localizations:localizations(a,i)}));
if(wanted.length!==20||wanted.reduce((n,a)=>n+a.points,0)!==1000) throw Error('Catalog invariant failed');
// Conservative local limits; validate every locale before contacting Apple.
for(const a of wanted)for(const l of a.localizations){
 if([...l.name].length>30||Buffer.byteLength(l.name)>30||!l.name.trim()) throw Error('Name exceeds local limit: '+a.id+' '+l.locale);
 for(const k of ['beforeEarnedDescription','afterEarnedDescription'])if([...l[k]].length>100||!l[k].trim())throw Error('Description exceeds local limit: '+a.id+' '+l.locale+' '+k);
}
console.log('Preflight: validated all 40 localized titles and descriptions');

let key;
function token(){
 if(!key) key=createPrivateKey(process.env.ASC_PRIVATE_KEY||'');
 const kid=process.env.ASC_KEY_ID,iss=process.env.ASC_ISSUER_ID;
 if(!kid||!iss) throw Error('Missing ASC credentials');
 const now=Math.floor(Date.now()/1000);
 const b=x=>Buffer.from(JSON.stringify(x)).toString('base64url');
 const message=b({alg:'ES256',kid,typ:'JWT'})+'.'+b({iss,iat:now,exp:now+300,aud:'appstoreconnect-v1'});
 return message+'.'+sign('sha256',Buffer.from(message),{key,dsaEncoding:'ieee-p1363'}).toString('base64url');
}
const delay=ms=>new Promise(r=>setTimeout(r,ms));
async function api(method,path,body,allow404=false){
 const url=new URL(path,BASE);
 if(url.origin!==BASE||url.username||url.password||!url.pathname.startsWith('/v1/')) throw Error('Unexpected API destination');
 if(method!=='GET'&&mode!=='apply') throw Error('Writes disabled');
 for(let attempt=0;attempt<4;attempt++){
  const r=await fetch(url,{method,redirect:'error',headers:{Authorization:'Bearer '+token(),'Content-Type':'application/json'},body:body?JSON.stringify(body):undefined,signal:AbortSignal.timeout(30000)});
  if(r.status===404&&allow404)return null;
  if(r.status===429&&attempt<3){await delay(2000*(attempt+1));continue;}
  if(!r.ok){
   const j=await r.json().catch(()=>({}));
   const codes=(j.errors||[]).map(e=>String(e.code||'').replace(/[^A-Za-z0-9_.-]/g,'')+(typeof e.source?.pointer==='string'?' '+e.source.pointer.replace(/[^A-Za-z0-9_./-]/g,'').slice(0,100):'')).join(',');
   throw Error(method+' '+url.pathname+' HTTP '+r.status+' '+codes);
  }
  return r.status===204?null:await r.json();
 }
 throw Error('Rate limit');
}
async function list(path){
 const all=[]; let next=path;
 for(let i=0;next&&i<50;i++){const j=await api('GET',next);if(!Array.isArray(j.data))throw Error('Expected collection');all.push(...j.data);next=j.links?.next;}
 if(next)throw Error('Pagination limit');
 return all;
}
const enc=encodeURIComponent;
const type='gameCenterAchievements', locType='gameCenterAchievementLocalizations', imgType='gameCenterAchievementImages';
const rel=(type,id)=>({data:{type,id}});
const resource=(type,attributes,relationships,id)=>({data:{type,...(id?{id}:{}),attributes,...(relationships?{relationships}:{})}});
function crc32(buf){let c=0xffffffff;for(const b of buf){c^=b;for(let i=0;i<8;i++)c=(c>>>1)^((c&1)?0xedb88320:0);}return(c^0xffffffff)>>>0;}
function chunk(name,data){const tag=Buffer.from(name),len=Buffer.alloc(4),crc=Buffer.alloc(4);len.writeUInt32BE(data.length);crc.writeUInt32BE(crc32(Buffer.concat([tag,data])));return Buffer.concat([len,tag,data,crc]);}
// Deterministic minimalist RGB PNG; no third-party fonts, assets or dependencies.
function icon(a,i){
 const n=1024, rows=Buffer.alloc((n*3+1)*n), header=Buffer.alloc(13);header.writeUInt32BE(n,0);header.writeUInt32BE(n,4);header[8]=8;header[9]=2;
 const time=a.metric==='seconds', accent=time?[225,225,225]:[182,182,182];
 for(let y=0;y<n;y++)for(let x=0;x<n;x++){
  const dx=x-512,dy=y-512,r=Math.hypot(dx,dy);
  const ring=r>278&&r<304;
  const mark=time?((Math.abs(dx)<14&&dy<0&&dy>-170)||(Math.abs(dy-dx*.6)<15&&dx>0&&dx<135)):(Math.abs(dx)<50&&Math.abs(dy)<50);
  const tier=y>790&&y<810&&x>=312&&x<312+(i%10+1)*40;
  const color=ring||mark||tier?accent:[12,12,12];const k=y*(n*3+1)+1+x*3;rows[k]=color[0];rows[k+1]=color[1];rows[k+2]=color[2];
 }
 return Buffer.concat([Buffer.from([137,80,78,71,13,10,26,10]),chunk('IHDR',header),chunk('IDAT',deflateSync(rows)),chunk('IEND',Buffer.alloc(0))]);
}
async function ensureImage(loc,a,i){
 const path='/v1/'+locType+'/'+enc(loc.id)+'/gameCenterAchievementImage';
 let existing=(await api('GET',path,undefined,true))?.data;
 if(existing?.attributes?.assetDeliveryState?.state==='COMPLETE')return 'existing complete';
 if(['UPLOAD_COMPLETE','UPLOADED'].includes(existing?.attributes?.assetDeliveryState?.state))return 'existing uploaded; processing not yet confirmed';
 if(existing&&existing.attributes?.assetDeliveryState?.state!=='AWAITING_UPLOAD')throw Error('Existing image state needs review: '+String(existing.attributes?.assetDeliveryState?.state||'unknown'));
 const png=icon(a,i);
 if(!existing)existing=(await api('POST','/v1/'+imgType,resource(imgType,{fileName:a.id+'.png',fileSize:png.length},{gameCenterAchievementLocalization:rel(locType,loc.id)}))).data;
 const ops=existing.attributes?.uploadOperations;
 if(!Array.isArray(ops)||!ops.length)throw Error('Missing image upload operations');
 for(const op of ops){
  const url=new URL(op.url);
  if(url.protocol!=='https:'||url.username||url.password||op.method!=='PUT'||!Number.isSafeInteger(op.offset)||!Number.isSafeInteger(op.length)||op.offset<0||op.length<=0||op.offset+op.length>png.length)throw Error('Invalid asset operation');
  const headers=new Headers();for(const h of op.requestHeaders||[]){if(['authorization','cookie'].includes(h.name.toLowerCase()))throw Error('Unexpected asset header');headers.set(h.name,h.value);}
  const r=await fetch(url,{method:'PUT',headers,body:png.subarray(op.offset,op.offset+op.length),redirect:'error',signal:AbortSignal.timeout(30000)});
  if(!r.ok)throw Error('Asset upload HTTP '+r.status);
 }
 await api('PATCH','/v1/'+imgType+'/'+enc(existing.id),resource(imgType,{uploaded:true},undefined,existing.id));
 return 'uploaded; processing not yet confirmed';
}
async function main(){
 const apps=await list('/v1/apps?filter%5BbundleId%5D='+enc(BUNDLE)+'&limit=10');
 if(apps.length!==1||apps[0].attributes?.bundleId!==BUNDLE)throw Error('Exact app not found');
 const detail=(await api('GET','/v1/apps/'+enc(apps[0].id)+'/gameCenterDetail')).data;
 if(!detail?.id||detail.type!=='gameCenterDetails')throw Error('Game Center not configured');
 const group=await api('GET','/v1/gameCenterDetails/'+enc(detail.id)+'/gameCenterGroup',undefined,true);
 if(group?.data&&(Array.isArray(group.data)?group.data.length:true))throw Error('Grouped Game Center app: stop to avoid cross-app edits');
 const current=await list('/v1/gameCenterDetails/'+enc(detail.id)+'/gameCenterAchievements?limit=100');
 const ids=new Set(wanted.map(a=>a.id));
 if(current.some(a=>!ids.has(a.attributes?.vendorIdentifier)||a.attributes?.archived))throw Error('Unexpected or archived achievements; stop without writing');
 const map=new Map(current.map(a=>[a.attributes.vendorIdentifier,a]));
 if(map.size!==current.length)throw Error('Duplicate achievement identifier');
 console.log('Target confirmed: '+BUNDLE+'; existing '+current.length+'/20');
 const report=[], failures=[];
 for(const [i,a] of wanted.entries()){
 try {
  let remote=map.get(a.id);
  const attrs={referenceName:a.referenceName,points:a.points,showBeforeEarned:true,repeatable:false};
  const changed=remote&&Object.entries(attrs).some(([k,v])=>remote.attributes[k]!==v);
  const action=!remote?'create':changed?'update':'unchanged';
  if(mode==='plan'){report.push(a.id+': '+action);continue;}
  if(!remote)remote=(await api('POST','/v1/'+type,resource(type,{...attrs,vendorIdentifier:a.id},{gameCenterDetail:rel('gameCenterDetails',detail.id)}))).data;
  else if(changed)remote=(await api('PATCH','/v1/'+type+'/'+enc(remote.id),resource(type,attrs,undefined,remote.id))).data;
  const locals=await list('/v1/'+type+'/'+enc(remote.id)+'/localizations?limit=100');
  for(const desired of a.localizations){
   try {
   let loc=locals.find(l=>l.attributes?.locale===desired.locale);
   if(!loc)loc=(await api('POST','/v1/'+locType,resource(locType,desired,{gameCenterAchievement:rel(type,remote.id)}))).data;
   else if(Object.entries(desired).some(([k,v])=>k!=='locale'&&loc.attributes[k]!==v)){
    const {locale,...changes}=desired;
    loc=(await api('PATCH','/v1/'+locType+'/'+enc(loc.id),resource(locType,changes,undefined,loc.id))).data;
   }
   const result=await ensureImage(loc,a,i);
   console.log(a.id+' '+desired.locale+': '+result);
   } catch(e) {const msg=a.id+' '+desired.locale+': '+e.message; failures.push(msg); console.error(msg);}
  }
  report.push(a.id+': '+action+'; localizations attempted');
 } catch(e) {const msg=a.id+': '+e.message;failures.push(msg);console.error(msg);}
 }
 if(mode==='apply'){
 const final=await list('/v1/gameCenterDetails/'+enc(detail.id)+'/gameCenterAchievements?limit=100');
 let localized=0, complete=0,pending=0;
 for(const a of final){
  if(!ids.has(a.attributes?.vendorIdentifier))continue;
  const locals=await list('/v1/'+type+'/'+enc(a.id)+'/localizations?limit=100');
  for(const l of locals.filter(x=>['zh-Hant','en-US'].includes(x.attributes?.locale))){
   localized++;
   const img=(await api('GET','/v1/'+locType+'/'+enc(l.id)+'/gameCenterAchievementImage',undefined,true))?.data;
   const state=img?.attributes?.assetDeliveryState?.state;
   if(state==='COMPLETE')complete++;
   else if(['UPLOADED','UPLOAD_COMPLETE'].includes(state))pending++;
   else failures.push(a.attributes.vendorIdentifier+' '+l.attributes.locale+' image state: '+(state||'missing'));
  }
 }
 const totals='Verified: '+final.length+'/20 achievements, '+localized+'/40 localizations, '+complete+'/40 completed images, '+pending+' images processing';
 console.log(totals);report.push(totals);
 if(final.length!==20||localized!==40||complete+pending!==40)failures.push('Incomplete remote totals');
}
report.push(...failures.map(x=>'ERROR: '+x));
console.log(report.join('\n'));
 if(process.env.GITHUB_STEP_SUMMARY){const {appendFile}=await import('node:fs/promises');await appendFile(process.env.GITHUB_STEP_SUMMARY,'# ChaiNothing Game Center '+mode+'\n\n'+report.map(s=>'- '+s).join('\n')+'\n');}
 if(failures.length)throw Error(failures.length+' issue(s); see report');
}
main().catch(e=>{console.error('Automation stopped: '+(e instanceof Error?e.message:'unknown error'));process.exitCode=1;});
