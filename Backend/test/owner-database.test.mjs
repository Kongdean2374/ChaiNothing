import test from 'node:test';
import assert from 'node:assert/strict';
import {ownerDatabase} from '../src/owner-database.mjs';
import worker from '../src/worker.mjs';
test('owner database only accepts exact reviewed queries; no arbitrary SQL or production table access',()=>{
 const calls=[];const db=ownerDatabase({prepare(sql){calls.push(sql);return {}; }});
 db.prepare('INSERT INTO enrollment_issue_commands VALUES(?,?,?,?)');
 assert.deepEqual(calls,['INSERT INTO owner_enrollment_issue_commands VALUES(?,?,?,?)']);
 for(const sql of ['SELECT * FROM players','DELETE FROM players','SELECT * FROM owner_players','DROP TABLE players','INSERT INTO enrollment_issue_commands VALUES(?,?,?,?); DELETE FROM players'])assert.throws(()=>db.prepare(sql),/Unapproved/);
 assert.equal(calls.length,1);
});
test('owner prefix defaults closed; bad token never touches DB; public endpoints remain closed',async()=>{
 const env={PRIVATE_ACCEPTANCE:'enabled',OWNER_TEST_TOKEN:'a'.repeat(64),OWNER_TEST_UNTIL_MS:String(Date.now()+60000),get DB(){throw Error('unexpected D1 access');}};
 const req=(path,headers={})=>new Request('https://example.invalid'+path,{method:'POST',headers});
 assert.equal((await worker.fetch(req('/owner-test/v1/status'),{})).status,404);
 assert.equal((await worker.fetch(req('/owner-test/v1/status',{Authorization:'Bearer '+'b'.repeat(64)}),env)).status,404);
 assert.equal((await worker.fetch(req('/v1/status',{Authorization:'Bearer '+'a'.repeat(64)}),env)).status,503);
});
