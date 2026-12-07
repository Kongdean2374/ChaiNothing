import sqlite3
import unittest
from pathlib import Path
class ChallengeTests(unittest.TestCase):
 def setUp(self):
  self.db=sqlite3.connect(':memory:',isolation_level=None)
  self.db.execute('PRAGMA foreign_keys=ON')
  for p in sorted((Path(__file__).resolve().parents[1]/'migrations').glob('*.sql')):
   self.db.executescript(p.read_text())
  self.db.execute("INSERT INTO players(player_id,last_sync_ms) VALUES('p',0)")
  self.db.execute("INSERT INTO devices(player_id,key_id,public_key) VALUES('p','key',?)",(bytes(91),))
  self.db.execute("INSERT INTO sync_challenges VALUES('p','key',?,300000,420000)",('a'*64,))
 def tearDown(self): self.db.close()
 def submit(self,nonce='a'*64,now=300001):
  self.db.execute("INSERT INTO challenged_sync_commands VALUES('p','key',?,0,0,1,1000,10,?)",(nonce,now))
 def test_one_use(self):
  self.submit()
  self.assertEqual(self.db.execute('SELECT count(*) FROM sync_challenges').fetchone(),(0,))
  with self.assertRaisesRegex(sqlite3.IntegrityError,'challenge_invalid'): self.submit()
  self.assertEqual(self.db.execute('SELECT taps FROM players').fetchone(),(10,))
 def test_expired_and_wrong(self):
  for nonce,now in [('b'*64,300001),('a'*64,420000)]:
   with self.assertRaisesRegex(sqlite3.IntegrityError,'challenge_invalid'): self.submit(nonce,now)
  self.assertEqual(self.db.execute('SELECT taps FROM players').fetchone(),(0,))
 def test_budget_failure_preserves_challenge(self):
  self.db.execute("INSERT INTO sync_budget VALUES(1,'1970-01-01',500)")
  with self.assertRaisesRegex(sqlite3.IntegrityError,'sync_budget_exhausted'): self.submit()
  self.assertEqual(self.db.execute('SELECT count(*) FROM sync_challenges').fetchone(),(1,))
  self.assertEqual(self.db.execute('SELECT taps FROM players').fetchone(),(0,))
if __name__=='__main__': unittest.main()
