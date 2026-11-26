load test_helper
setup() { common_setup; J="$CLAUDE_PLUGIN_DATA/feedback.jsonl"; }
teardown() { common_teardown; }

entry() { jq -r "$1" "$J"; }

@test "guard : un refus est journalisé avec sa règle, l'agent et le détail" {
  run bash "$SCRIPTS/guard.sh" <<<"$(edit_input nabc-dev:code-implementer tests/Acceptance/X.php)"
  is_denied
  [ "$(entry '[.source,.rule,.agent,.detail,.project,.session] | join("|")')" = \
    "guard|acceptance-agent|code-implementer|tests/Acceptance/X.php|$REPO|t" ]
}

@test "guard : chaque règle a son identifiant" {
  run bash "$SCRIPTS/guard.sh" <<<"$(bash_input 'git push')"
  run bash "$SCRIPTS/guard.sh" <<<"$(bash_input 'git commit --no-verify -m x')"
  run bash "$SCRIPTS/guard.sh" <<<"$(edit_input '' tests/Acceptance/X.php)"
  run bash "$SCRIPTS/guard.sh" <<<"$(edit_input nabc-dev:test-writer app/X.php)"
  [ "$(entry .rule | paste -sd ' ')" = "protected-push no-verify acceptance-main test-writer-scope" ]
}

@test "guard : une action permise n'écrit rien" {
  run bash "$SCRIPTS/guard.sh" <<<"$(bash_input 'ls -la')"
  [ -z "$output" ]
  [ ! -e "$J" ]
}

@test "guard : config invalide journalisée, action toujours bloquée" {
  echo '{ invalide' >"$REPO/.claude/nabc.json"
  run bash "$SCRIPTS/guard.sh" <<<"$(bash_input 'ls')"
  [ "$status" -eq 2 ]
  [ "$(entry .rule)" = config-invalid ]
}

@test "guard : un plantage est journalisé, action toujours bloquée" {
  # PATH without realpath: guard.sh crashes on its first path resolution
  mkdir -p "$TMP/bin"
  for f in /usr/bin/* /bin/*; do
    [ "$(basename "$f")" = realpath ] || ln -sf "$f" "$TMP/bin/$(basename "$f")" 2>/dev/null || true
  done
  PATH="$TMP/bin" run bash "$SCRIPTS/guard.sh" <<<"$(edit_input '' app/X.php)"
  [ "$status" -eq 2 ]
  [[ "$output" == *"a échoué"* ]]
  [ "$(entry .rule)" = guard-crash ]
}

@test "journal indisponible : le refus est rendu quand même" {
  INSTALLED="$TMP/copy"; mkdir -p "$INSTALLED"; cp -r "$SCRIPTS" "$INSTALLED/scripts"
  rm "$INSTALLED/scripts/feedback.sh"
  run bash "$INSTALLED/scripts/guard.sh" <<<"$(bash_input 'git push')"
  [ "$status" -eq 0 ]
  is_denied
}

@test "stop-gate : impasse et tentatives épuisées journalisées" {
  set_cfg '.commands.gate = "exit 1"'
  bash "$SCRIPTS/session-start.sh" <<<"$(session_input)" >/dev/null
  echo change >"$REPO/new.txt"
  echo tests/Acceptance/X.php >"$CLAUDE_PLUGIN_DATA/sessions/t.acceptance_denied"
  bash "$SCRIPTS/stop-gate.sh" <<<"$(session_input)" >/dev/null
  for _ in 1 2 3; do bash "$SCRIPTS/stop-gate.sh" <<<"$(session_input)" >/dev/null 2>&1 || true; done
  [ "$(entry '.source + "/" + .rule' | paste -sd ' ')" = "stop-gate/gate-impasse stop-gate/gate-exhausted" ]
  [ "$(entry 'select(.rule=="gate-impasse") | .detail')" = tests/Acceptance/X.php ]
}

@test "session-start : le contexte donne la commande de signalement avec les vrais chemins" {
  run bash "$SCRIPTS/session-start.sh" <<<"$(session_input)"
  [[ "$output" == *"bash $SCRIPTS/feedback.sh --data $CLAUDE_PLUGIN_DATA report"* ]]
  [[ "$output" == *"/nabc-dev:improve"* ]]
}

@test "session-start : sans dossier de données, pas de commande devinée" {
  unset CLAUDE_PLUGIN_DATA
  export TMPDIR="$TMP"
  run bash "$SCRIPTS/session-start.sh" <<<"$(session_input)"
  [[ "$output" != *"feedback.sh"* ]]
}

@test "agents : avec Bash, la commande de signalement ; sans Bash, la section du résumé" {
  for f in "$PLUGIN_ROOT"/agents/*.md; do
    if grep -q '^tools:.*Bash' "$f"; then
      grep -qF 'bash "${CLAUDE_PLUGIN_ROOT}/scripts/feedback.sh" --data "${CLAUDE_PLUGIN_DATA}" report --agent' "$f" || { echo "$f"; false; }
    else
      grep -qF '« Défaut du plugin »' "$f" || { echo "$f"; false; }
    fi
  done
}
