import sqlite3
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
class AtomicSyncTests(unittest.TestCase):
    def setUp(self):
        self.db = sqlite3.connect(':memory:', isolation_level=None)
        self.db.execute('PRAGMA foreign_keys = ON')
        for path in sorted((ROOT / 'migrations').glob('*.sql')):
            self.db.executescript(path.read_text())
        self.db.execute("INSERT INTO players(player_id,last_sync_ms) VALUES('p',0)")
        self.db.execute("INSERT INTO devices(player_id,key_id,public_key) VALUES('p','key',?)", (bytes(91),))
    def tearDown(self):
        self.db.close()
    def submit(self, seq=0, old=0, counter=1, elapsed=1000, taps=100, now=300000):
        self.db.execute("INSERT INTO sync_commands VALUES('p',?,?,?,?,?,?,?)", (seq,old,'key',counter,elapsed,taps,now))
    def snapshot(self):
        return self.db.execute('SELECT elapsed_ms,taps,sequence,version FROM players').fetchone()
    def test_success_and_replay(self):
        self.submit()
        self.assertEqual(self.snapshot(), (1000,100,1,1))
        self.assertEqual(self.db.execute('SELECT assertion_counter FROM devices').fetchone(), (1,))
        self.assertEqual(self.db.execute('SELECT accepted_batches FROM sync_budget').fetchone(), (1,))
        self.assertEqual(self.db.execute('SELECT count(*) FROM sync_commands').fetchone(), (0,))
        with self.assertRaisesRegex(sqlite3.IntegrityError,'sync_conflict'):
            self.submit()
        self.assertEqual(self.snapshot(), (1000,100,1,1))
    def test_budget_rolls_back(self):
        self.db.execute("INSERT INTO sync_budget VALUES(1,'1970-01-01',500)")
        with self.assertRaisesRegex(sqlite3.IntegrityError,'sync_budget_exhausted'):
            self.submit()
        self.assertEqual(self.snapshot(), (0,0,0,0))
        self.assertEqual(self.db.execute('SELECT assertion_counter FROM devices').fetchone(), (0,))
        self.assertEqual(self.db.execute('SELECT count(*) FROM sync_commands').fetchone(), (0,))
        self.submit(now=86400000)
        self.assertEqual(self.db.execute('SELECT accepted_batches FROM sync_budget').fetchone(), (1,))
    def test_banned_and_excess_time(self):
        with self.assertRaisesRegex(sqlite3.IntegrityError,'sync_conflict'):
            self.submit(elapsed=305001)
        self.db.execute("UPDATE players SET status='banned'")
        with self.assertRaisesRegex(sqlite3.IntegrityError,'sync_conflict'):
            self.submit()
        self.assertEqual(self.snapshot(), (0,0,0,0))
    def test_stale_counter(self):
        self.submit()
        with self.assertRaisesRegex(sqlite3.IntegrityError,'sync_conflict'):
            self.submit(seq=1, old=0, counter=2, now=600000)
        self.assertEqual(self.snapshot(), (1000,100,1,1))
if __name__ == '__main__':
    unittest.main()
