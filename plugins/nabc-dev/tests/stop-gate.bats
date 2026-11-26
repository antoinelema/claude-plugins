load test_helper
setup() {
  common_setup
  set_cfg '.commands.gate = "echo sortie-de-la-gate; exit 1"'
  bash "$SCRIPTS/session-start.sh" <<<"$(session_input)" >/dev/null
}
teardown() { common_teardown; }

stop() { run bash "$SCRIPTS/stop-gate.sh" <<<"$(session_input)"; }
attempts() { cat "$CLAUDE_PLUGIN_DATA/sessions/t.attempts"; }

@test "la session n'a rien modifié : la gate n'est pas lancée" {
  stop
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "gate rouge : Claude reçoit la sortie et continue, compteur à 1" {
  echo change >"$REPO/new.txt"
  stop
  [ "$status" -eq 2 ]
  [[ "$output" == *"sortie-de-la-gate"* ]]
  [[ "$output" == *"tentative 1/3"* ]]
  [ "$(attempts)" = 1 ]
}

@test "un commit pendant la session déclenche la gate" {
  echo change >"$REPO/new.txt"
  git -C "$REPO" add -A && git -C "$REPO" commit -qm x
  stop
  [ "$status" -eq 2 ]
}

@test "trois échecs : Claude peut s'arrêter avec intervention manuelle requise" {
  echo change >"$REPO/new.txt"
  stop; [ "$status" -eq 2 ]
  stop; [ "$status" -eq 2 ]
  stop
  [ "$status" -eq 0 ]
  [[ "$output" == *"intervention manuelle requise"* ]]
  [[ "$output" == *'"systemMessage"'* ]]
}

@test "gate verte : arrêt autorisé, puis tour sans modification ignoré" {
  set_cfg '.commands.gate = "touch '"$TMP"'/ran"'
  bash "$SCRIPTS/session-start.sh" <<<"$(session_input)" >/dev/null
  echo change >"$REPO/new.txt"
  stop
  [ "$status" -eq 0 ]
  [ -f "$TMP/ran" ]
  rm "$TMP/ran"
  stop
  [ ! -f "$TMP/ran" ]
}

@test "modifications antérieures à la session : pas de gate" {
  echo avant >"$REPO/dirty.txt"
  bash "$SCRIPTS/session-start.sh" <<<"$(session_input)" >/dev/null
  stop
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

denied_note() { echo "$1" >>"$CLAUDE_PLUGIN_DATA/sessions/t.acceptance_denied"; }

@test "impasse : gate rouge après un refus du verrou, arrêt dès le premier essai" {
  echo change >"$REPO/new.txt"
  denied_note tests/Acceptance/PasswordReset/OtherDevicesTest.php
  stop
  [ "$status" -eq 0 ]
  [[ "$output" == *'"systemMessage"'* ]]
  [[ "$output" == *"test figé"* ]]
  [[ "$output" == *"tests/Acceptance/PasswordReset/OtherDevicesTest.php"* ]]
  [[ "$output" == *"/nabc-dev:acceptance"* ]]
  [[ "$output" == *"NABC_ALLOW_ACCEPTANCE_EDIT=1 claude --continue"* ]]
  [[ "$output" == *"terminal (pas dans la conversation)"* ]]
  [ ! -f "$CLAUDE_PLUGIN_DATA/sessions/t.attempts" ]
}

@test "impasse : la note du refus ne vaut que pour un tour" {
  echo change >"$REPO/new.txt"
  denied_note tests/Acceptance/X.php
  stop; [ "$status" -eq 0 ]
  stop
  [ "$status" -eq 2 ]
  [[ "$output" == *"tentative 1/3"* ]]
}

@test "sans refus du verrou, des tests d'acceptance rouges renvoient Claude au travail" {
  set_cfg '.commands.gate = "echo \"1) Tests\\\\Acceptance\\\\XTest::story_1\"; exit 1"'
  bash "$SCRIPTS/session-start.sh" <<<"$(session_input)" >/dev/null
  echo change >"$REPO/new.txt"
  stop
  [ "$status" -eq 2 ]
  [[ "$output" == *"tentative 1/3"* ]]
}

@test "gate verte : la note d'un refus est effacée" {
  set_cfg '.commands.gate = "true"'
  bash "$SCRIPTS/session-start.sh" <<<"$(session_input)" >/dev/null
  echo change >"$REPO/new.txt"
  denied_note tests/Acceptance/X.php
  stop
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -f "$CLAUDE_PLUGIN_DATA/sessions/t.acceptance_denied" ]
}

@test "nouvelle session (relance avec la dérogation) : la note d'un refus est effacée" {
  denied_note tests/Acceptance/X.php
  bash "$SCRIPTS/session-start.sh" <<<"$(session_input)" >/dev/null
  [ ! -f "$CLAUDE_PLUGIN_DATA/sessions/t.acceptance_denied" ]
}

@test "bout en bout : refus réel de guard.sh puis gate rouge → arrêt au premier essai" {
  echo change >"$REPO/new.txt"
  run bash "$SCRIPTS/guard.sh" <<<"$(edit_input '' tests/Acceptance/PasswordReset/OtherDevicesTest.php)"
  is_denied
  stop
  [ "$status" -eq 0 ]
  [[ "$output" == *"test figé"* ]]
  [[ "$output" == *"OtherDevicesTest.php"* ]]
}
