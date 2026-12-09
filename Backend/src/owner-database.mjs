// Exact static SQL allowlist for owner acceptance only. Unknown queries fail closed.
export const ownerTables=Object.freeze(["owner_players","owner_devices","owner_sync_budget","owner_sync_commands","owner_sync_challenges","owner_challenged_sync_commands","owner_enrollment_challenges","owner_enrollment_issue_commands","owner_device_receipts","owner_enrollment_commit_commands","owner_player_moderation","owner_review_commands","owner_moderation_commands"]);
const statements=new Map([
  [
    "INSERT INTO enrollment_issue_commands VALUES(?,?,?,?)",
    "INSERT INTO owner_enrollment_issue_commands VALUES(?,?,?,?)"
  ],
  [
    "SELECT issued_ms,expires_ms FROM enrollment_challenges WHERE player_id=? AND key_id=? AND nonce=?",
    "SELECT issued_ms,expires_ms FROM owner_enrollment_challenges WHERE player_id=? AND key_id=? AND nonce=?"
  ],
  [
    "INSERT INTO enrollment_commit_commands VALUES(?,?,?,?,?,?)",
    "INSERT INTO owner_enrollment_commit_commands VALUES(?,?,?,?,?,?)"
  ],
  [
    "SELECT p.player_id,p.status,p.elapsed_ms,p.taps,p.sequence,p.version,p.last_sync_ms,p.published_version,COALESCE(m.reset_generation,0) AS reset_generation,d.key_id,d.public_key,d.assertion_counter FROM players p JOIN devices d ON d.player_id=p.player_id LEFT JOIN player_moderation m ON m.player_id=p.player_id WHERE p.player_id=? AND d.key_id=?",
    "SELECT p.player_id,p.status,p.elapsed_ms,p.taps,p.sequence,p.version,p.last_sync_ms,p.published_version,COALESCE(m.reset_generation,0) AS reset_generation,d.key_id,d.public_key,d.assertion_counter FROM owner_players p JOIN owner_devices d ON d.player_id=p.player_id LEFT JOIN owner_player_moderation m ON m.player_id=p.player_id WHERE p.player_id=? AND d.key_id=?"
  ],
  [
    "SELECT p.*, d.key_id, d.assertion_counter FROM players p JOIN devices d ON d.player_id = p.player_id WHERE p.player_id = ?",
    "SELECT p.*, d.key_id, d.assertion_counter FROM owner_players p JOIN owner_devices d ON d.player_id = p.player_id WHERE p.player_id = ?"
  ],
  [
    "INSERT INTO review_commands VALUES(?,?,?,?,?,?,?,?,?)",
    "INSERT INTO owner_review_commands VALUES(?,?,?,?,?,?,?,?,?)"
  ],
  [
    "INSERT INTO challenged_sync_commands(player_id,key_id,nonce,expected_sequence,expected_counter,next_counter,elapsed_delta,taps_delta,now_ms) VALUES(?,?,?,?,?,?,?,?,?)",
    "INSERT INTO owner_challenged_sync_commands(player_id,key_id,nonce,expected_sequence,expected_counter,next_counter,elapsed_delta,taps_delta,now_ms) VALUES(?,?,?,?,?,?,?,?,?)"
  ],
  [
    "INSERT INTO sync_challenges(player_id,key_id,nonce,issued_ms,expires_ms)\n SELECT p.player_id,d.key_id,?,?,? FROM players p JOIN devices d ON d.player_id=p.player_id\n WHERE p.player_id=? AND d.key_id=? AND p.status='active' AND ?-p.last_sync_ms>=300000\n ON CONFLICT(player_id) DO UPDATE SET key_id=excluded.key_id,nonce=excluded.nonce,\n issued_ms=excluded.issued_ms,expires_ms=excluded.expires_ms\n WHERE excluded.issued_ms-sync_challenges.issued_ms>=?",
    "INSERT INTO owner_sync_challenges(player_id,key_id,nonce,issued_ms,expires_ms)\n SELECT p.player_id,d.key_id,?,?,? FROM owner_players p JOIN owner_devices d ON d.player_id=p.player_id\n WHERE p.player_id=? AND d.key_id=? AND p.status='active' AND ?-p.last_sync_ms>=300000\n ON CONFLICT(player_id) DO UPDATE SET key_id=excluded.key_id,nonce=excluded.nonce,\n issued_ms=excluded.issued_ms,expires_ms=excluded.expires_ms\n WHERE excluded.issued_ms-owner_sync_challenges.issued_ms>=?"
  ]
]);
export function ownerDatabase(db){
 if(!db||typeof db.prepare!=='function')throw Error('Missing D1');
 return Object.freeze({prepare(sql){const isolated=statements.get(sql);if(!isolated)throw Error('Unapproved owner SQL');return db.prepare(isolated);}});
}
