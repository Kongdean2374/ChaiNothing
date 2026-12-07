import test from 'node:test';
import assert from 'node:assert/strict';
import { planSync, MIN_SYNC_MS } from '../src/sync.mjs';
import worker from '../src/worker.mjs';

const player = { elapsedMs: 1000, taps: 10, sequence: 0, lastSyncMs: 1000, version: 0, status: 'active' };
const now = player.lastSyncMs + MIN_SYNC_MS;
const batch = { sequence: 1, elapsedMs: 1000, taps: 100, clockAnomalies: 0 };

test('accepts cumulative deltas including autoclickers', () => {
  assert.deepEqual(planSync(player, batch, now), {
    ok: true, next: { elapsedMs: 2000, taps: 110, sequence: 1, lastSyncMs: now, version: 1 }
  });
  assert.equal(planSync(player, {...batch,taps: 1000000},now).ok,true);
});
test('rejects replay, gaps, rate, excess time, clock anomaly and banned player', () => {
  for (const [p,b,t,code] of [
    [player,{...batch,sequence:0},now,'replay'],
    [player,{...batch,sequence:2},now,'sequence_gap'],
    [player,batch,now-1,'rate_limited'],
    [player,{...batch,elapsedMs:MIN_SYNC_MS+5001},now,'time_outside_window'],
    [player,{...batch,clockAnomalies:1},now,'review'],
    [{...player,status:'banned'},batch,now,'restricted'],
    [{...player,taps:Number.MAX_SAFE_INTEGER},batch,now,'overflow'],
    [player,{...batch,taps:-1},now,'invalid'],
    [player,{...batch,elapsedMs:0},now,'invalid_duration']
  ]) assert.deepEqual(planSync(p,b,t), {ok:false,code});
});
test('public sync and enrollment fail closed', async () => {
  for(const path of ['/v1/sync','/v1/enroll']){
    const res = await worker.fetch(new Request('https://example.invalid'+path,{method:'POST'}));
    assert.equal(res.status,503);
  }
  const res = await worker.fetch(new Request('https://example.invalid/health'));
  assert.equal((await res.json()).competition,false);
});
