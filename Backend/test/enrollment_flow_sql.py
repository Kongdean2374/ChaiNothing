import sqlite3, pathlib, unittest
class EnrollmentFlowTests(unittest.TestCase):
 def setUp(self):
  self.db=sqlite3.connect(':memory:',isolation_level=None)
  self.db.execute('PRAGMA foreign_keys=ON')
  for p in sorted((pathlib.Path(__file__).resolve().parents[1]/'migrations').glob('*.sql')):
   self.db.executescript(p.read_text())
 def tearDown(self): self.db.close()
 def issue(self,player='p',key='a'*44,nonce='b'*64,now=1000):
  self.db.execute('INSERT INTO enrollment_issue_commands VALUES(?,?,?,?)',(player,key,nonce,now))
 def commit(self,player='p',key='a'*44,nonce='b'*64,now=2000,receipt=b'receipt'):
  self.db.execute('INSERT INTO enrollment_commit_commands VALUES(?,?,?,?,?,?)',(player,key,nonce,now,bytes(91),receipt))
 def count(self,t): return self.db.execute('SELECT count(*) FROM '+t).fetchone()[0]
 def test_guest_and_pending_are_not_players(self):
  self.assertEqual(self.count('players'),0)
  self.issue()
  self.assertEqual(self.count('players'),0)
  self.assertEqual(self.count('enrollment_issue_commands'),0)
  self.commit()
  self.assertEqual(self.db.execute('SELECT elapsed_ms,taps,last_sync_ms FROM players').fetchone(),(0,0,2000))
  self.assertEqual(self.count('devices'),1)
  self.assertEqual(self.count('device_receipts'),1)
  self.assertEqual(self.count('enrollment_challenges'),0)
  self.assertEqual(self.count('enrollment_commit_commands'),0)
  with self.assertRaisesRegex(sqlite3.IntegrityError,'enrollment_challenge_invalid'): self.commit()
  with self.assertRaisesRegex(sqlite3.IntegrityError,'enrollment_conflict'): self.issue()
 def test_binding_expiration_and_rollback(self):
  self.issue()
  for args in [{'player':'wrong'},{'key':'c'*44},{'nonce':'d'*64},{'now':121000}]:
   with self.assertRaisesRegex(sqlite3.IntegrityError,'enrollment_challenge_invalid'): self.commit(**args)
  with self.assertRaises(sqlite3.IntegrityError): self.commit(receipt=bytes(4097))
  self.assertEqual(self.count('players'),0)
  self.assertEqual(self.count('devices'),0)
  self.assertEqual(self.count('enrollment_challenges'),1)
  self.commit()
 def test_reissue_and_key_reuse(self):
  self.issue()
  with self.assertRaisesRegex(sqlite3.IntegrityError,'enrollment_conflict'): self.issue(now=2000)
  with self.assertRaisesRegex(sqlite3.IntegrityError,'enrollment_conflict'): self.issue(player='q',nonce='d'*64)
  self.issue(nonce='c'*64,now=31000)
  with self.assertRaisesRegex(sqlite3.IntegrityError,'enrollment_challenge_invalid'): self.commit(now=32000)
  self.commit(nonce='c'*64,now=32000)
  with self.assertRaisesRegex(sqlite3.IntegrityError,'enrollment_conflict'): self.issue(player='q',nonce='d'*64,now=40000)
 def test_pending_cap_and_cleanup(self):
  for i in range(500): self.issue(player=str(i),key=str(i).zfill(44),nonce=str(i).zfill(64))
  with self.assertRaisesRegex(sqlite3.IntegrityError,'enrollment_pending_capacity'): self.issue(player='overflow')
  self.issue(player='after-expiry',now=121000)
  self.assertEqual(self.count('enrollment_challenges'),1)
 def test_receipts_cascade(self):
  self.issue()
  self.commit()
  self.db.execute("DELETE FROM players WHERE player_id='p'")
  self.assertEqual(self.count('devices'),0)
  self.assertEqual(self.count('device_receipts'),0)
if __name__=='__main__': unittest.main()
