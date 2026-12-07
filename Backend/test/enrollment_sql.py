import sqlite3, pathlib, unittest
class CapacityTests(unittest.TestCase):
    def setUp(self):
        self.db=sqlite3.connect(':memory:')
        root=pathlib.Path(__file__).resolve().parents[1]
        for file in sorted((root/'migrations').glob('*.sql')):
            self.db.executescript(file.read_text())
    def test_player_bound(self):
        self.db.executemany("INSERT INTO players(player_id,last_sync_ms) VALUES(?,0)", ((str(i),) for i in range(5000)))
        with self.assertRaisesRegex(sqlite3.IntegrityError,'enrollment_capacity'):
            self.db.execute("INSERT INTO players(player_id,last_sync_ms) VALUES('overflow',0)")
    def test_key_bound(self):
        self.db.execute("INSERT INTO players(player_id,last_sync_ms) VALUES('player',0)")
        with self.assertRaisesRegex(sqlite3.IntegrityError,'invalid_device_key_size'):
            self.db.execute("INSERT INTO devices(player_id,key_id,public_key) VALUES('player','key',?)",(bytes(513),))
        self.db.execute("INSERT INTO devices(player_id,key_id,public_key) VALUES('player','key',?)",(bytes(91),))
        with self.assertRaisesRegex(sqlite3.IntegrityError,'invalid_device_key_size'):
            self.db.execute("UPDATE devices SET public_key=?",(bytes(1),))
if __name__=='__main__': unittest.main()
