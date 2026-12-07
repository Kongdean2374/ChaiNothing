const time=[60,600,1800,3600,36000,86400,360000,1800000,3600000,36000000];
const taps=[1,10,100,1000,10000,50000,100000,500000,1000000,10000000];
export const achievements=Object.freeze([
 ...time.map(n=>Object.freeze({id:'nothing.time.'+n,metric:'seconds',threshold:n,points:50})),
 ...taps.map(n=>Object.freeze({id:'nothing.taps.'+n,metric:'taps',threshold:n,points:50}))
]);
export const leaderboards=Object.freeze({seconds:'nothing.total.time',taps:'nothing.total.taps',points:'nothing.total.achievements'});
// Only server-persisted totals are accepted by the caller, never client scores.
export function publicationPlan(player) {
 if (!player || player.status!=='active' || !Number.isSafeInteger(player.elapsed_ms) ||
     !Number.isSafeInteger(player.taps) || player.elapsed_ms<0 || player.taps<0) return null;
 const values={seconds:Math.floor(player.elapsed_ms/1000),taps:player.taps};
 const earned=achievements.filter(a=>values[a.metric]>=a.threshold);
 const points=earned.reduce((s,a)=>s+a.points,0);
 return {scores:[{id:leaderboards.seconds,score:values.seconds},{id:leaderboards.taps,score:values.taps},
 {id:leaderboards.points,score:points}], achievements:earned.map(a=>({id:a.id,percentageAchieved:100}))};
}
