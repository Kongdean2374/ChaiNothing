import sqlite3,pathlib,unittest
class PublicationTests(unittest.TestCase):
 def setUp(self):
  self.db=sqlite3.connect(':memory:',isolation_level=None)
  self.db.execute('PRAGMA foreign_keys=ON')
  for p in sorted((pathlib.Path(__file__).resolve().parents[1]/'migrations').glob('*.sql')): self.db.executescript(p.read_text())
  self.db.execute("INSERT INTO players(player_id,last_sync_ms,version) VALUES('p',0,1)")
  self.db.execute("INSERT INTO publication_state(player_id) VALUES('p')")
 def tearDown(self): self.db.close()
 def claim(self,lease='a'*64,now=1000):
  return self.db.execute("UPDATE publication_state SET lease=?,lease_until=?,exposed=1,attempts=attempts+1 WHERE player_id='p' AND blocked=0 AND attempts<5 AND (lease IS NULL OR lease_until<=?) RETURNING attempts",(lease,now+60000,now)).fetchone()
 def test_budget_and_single_lease(self):
  self.assertEqual(self.claim(),(1,))
  self.assertIsNone(self.claim('b'*64,2000))
  self.assertEqual(self.db.execute('SELECT requests FROM publication_budget').fetchone(),(1,))
  self.assertEqual(self.claim('b'*64,61000),(2,))
  self.assertEqual(self.db.execute('SELECT requests FROM publication_budget').fetchone(),(2,))
 def test_budget_rolls_back(self):
  self.db.execute("INSERT INTO publication_budget VALUES(1,'1970-01-01',500)")
  with self.assertRaisesRegex(sqlite3.IntegrityError,'publication_budget_exhausted'): self.claim()
  self.assertEqual(self.db.execute('SELECT exposed,attempts,lease FROM publication_state').fetchone(),(0,0,None))
  self.assertEqual(self.claim(now=86400000),(1,))
 def test_partial_publication_blocks_ban_clear(self):
  self.claim()
  self.db.execute("UPDATE players SET status='banned'")
  with self.assertRaisesRegex(sqlite3.IntegrityError,'moderation_conflict'): self.db.execute("UPDATE players SET status='active'")
 def test_attempts_capped(self):
  for i in range(5): self.assertEqual(self.claim(str(i)*64,1000+i*60000),(i+1,))
  self.assertIsNone(self.claim('f'*64,301000))
if __name__=='__main__': unittest.main()
