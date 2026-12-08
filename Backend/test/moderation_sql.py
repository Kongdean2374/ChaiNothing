import sqlite3, pathlib, unittest
class ModerationTests(unittest.TestCase):
 def setUp(self):
  self.db=sqlite3.connect(':memory:',isolation_level=None)
  self.db.execute('PRAGMA foreign_keys=ON')
  for p in sorted((pathlib.Path(__file__).resolve().parents[1]/'migrations').glob('*.sql')):
   self.db.executescript(p.read_text())
  self.db.execute("INSERT INTO players(player_id,elapsed_ms,taps,sequence,last_sync_ms,version) VALUES('p',10000,300,5,0,8)")
  self.db.execute("INSERT INTO devices(player_id,key_id,public_key,assertion_counter) VALUES('p','key',?,3)",(bytes(91),))
  self.db.execute("INSERT INTO sync_challenges VALUES('p','key',?,300000,420000)",('a'*64,))
 def tearDown(self): self.db.close()
 def state(self):
  return self.db.execute("SELECT status,elapsed_ms,taps,sequence,version FROM players").fetchone()
 def review(self,nonce='a'*64,version=8,counter=4,now=300001):
  self.db.execute("INSERT INTO review_commands VALUES('p','key',?,5,?,3,?,'clock_anomaly',?)",(nonce,version,counter,now))
 def admin(self,version,status,action,now=301000,expires=400000):
  self.db.execute("INSERT INTO moderation_commands VALUES('p',?,?,?,300000,?,?)",(version,status,action,expires,now))
 def test_review_preserves_totals_and_consumes_challenge(self):
  self.review()
  self.assertEqual(self.state(),('review',10000,300,5,9))
  self.assertEqual(self.db.execute('SELECT assertion_counter FROM devices').fetchone(),(4,))
  self.assertEqual(self.db.execute('SELECT count(*) FROM sync_challenges').fetchone(),(0,))
  self.assertEqual(self.db.execute('SELECT count(*) FROM sync_budget').fetchone(),(0,))
  with self.assertRaisesRegex(sqlite3.IntegrityError,'moderation_conflict'): self.review()
  self.admin(9,'review','clear_review')
  self.assertEqual(self.state(),('active',10000,300,5,10))
 def test_invalid_challenge_and_race(self):
  for args in [{'nonce':'b'*64},{'version':7},{'counter':3},{'now':420000}]:
   with self.assertRaisesRegex(sqlite3.IntegrityError,'moderation_conflict'): self.review(**args)
  self.assertEqual(self.state(),('active',10000,300,5,8))
 def test_confirm_and_unlock_preserve_replay_counters(self):
  self.review()
  self.admin(9,'review','confirm_fraud')
  self.assertEqual(self.state(),('banned',0,0,5,10))
  self.assertEqual(self.db.execute('SELECT reset_generation FROM player_moderation').fetchone(),(1,))
  self.admin(10,'banned','clear_ban')
  self.assertEqual(self.state(),('active',0,0,5,11))
  self.assertEqual(self.db.execute('SELECT reset_generation FROM player_moderation').fetchone(),(1,))
  self.assertEqual(self.db.execute('SELECT assertion_counter FROM devices').fetchone(),(4,))
  with self.assertRaisesRegex(sqlite3.IntegrityError,'moderation_conflict'): self.admin(10,'banned','clear_ban')
 def test_admin_expiry_and_status(self):
  for v,s,a,n in [(8,'active','clear_review',301000),(7,'active','confirm_fraud',301000),(8,'active','confirm_fraud',400000)]:
   with self.assertRaisesRegex(sqlite3.IntegrityError,'moderation_conflict'): self.admin(v,s,a,now=n)
  self.assertEqual(self.state(),('active',10000,300,5,8))
 def test_published_ban_requires_reconciliation(self):
  self.db.execute('UPDATE players SET published_version=7')
  self.admin(8,'active','confirm_fraud')
  with self.assertRaisesRegex(sqlite3.IntegrityError,'moderation_conflict'): self.admin(9,'banned','clear_ban')
  self.assertEqual(self.state(),('banned',0,0,5,9))
if __name__=='__main__': unittest.main()
