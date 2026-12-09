import {makeEnrollmentService} from './enrollment-service.mjs';
import {makeCompetitionService} from './competition-service.mjs';
import {makeCompetitionHttp} from './competition-http.mjs';

// Private integration composition only. Never import this from the public
// Worker before genuine Apple verification and deployment review are complete.
// No credentials, remote URLs or trust policy are derived from HTTP input.
export function makePrivateCompetitionHandler(options={}){
 if(options.enabled!==true)return makeCompetitionHttp();
 const {db,appId,environment,policy,resolveTrustedAppleKey,verifyChainAndReceipt,now=Date.now}=options;
 if(!db||typeof db.prepare!=='function'||!/^([A-Z0-9]{10})\.cc\.chaihome\.nothing$/.test(appId||'')||
    !['development','production'].includes(environment)||
    !policy||policy.requireExtensions!==true||
    !Array.isArray(policy.categories)||policy.categories.length===0||
    !policy.categories.every(x=>Number.isSafeInteger(x)&&x>=0)||
    !Array.isArray(policy.versions)||policy.versions.length===0||
    !policy.versions.every(x=>typeof x==='string'&&x.length>0&&x.length<=128)||
    typeof resolveTrustedAppleKey!=='function'||typeof verifyChainAndReceipt!=='function'||
    typeof now!=='function')throw Error('Incomplete private competition trust configuration');
 const trustPolicy=Object.freeze({requireExtensions:true,categories:Object.freeze([...policy.categories]),
    versions:Object.freeze([...policy.versions])});
 const common={db,appId,policy:trustPolicy,resolveTrustedAppleKey,now};
 const enrollment=makeEnrollmentService({...common,environment,verifyChainAndReceipt});
 const competition=makeCompetitionService(common);
 return makeCompetitionHttp({enabled:true,enrollment,competition});
}
