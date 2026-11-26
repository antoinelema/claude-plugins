load test_helper
# An installed copy, outside any git repository, like ~/.claude/plugins/cache/<mkt>/nabc-dev/<version>
setup() {
  common_setup
  INSTALLED="$TMP/cache/nabc/nabc-dev/0.1.0"
  mkdir -p "$INSTALLED"
  cp -r "$PLUGIN_ROOT/scripts" "$PLUGIN_ROOT/hooks" "$INSTALLED/"
  GUARD="$INSTALLED/scripts/guard.sh"
}
teardown() { common_teardown; }

guard() { run bash "$GUARD" <<<"$1"; }
bash_in() { # cwd command [agent]
  jq -nc --arg cwd "$1" --arg c "$2" --arg a "${3:-}" \
    '{cwd:$cwd,session_id:"t",tool_name:"Bash",tool_input:{command:$c}} + (if $a == "" then {} else {agent_type:$a} end)'
}
edit_abs() { # cwd absolute-file [agent]
  jq -nc --arg cwd "$1" --arg f "$2" --arg a "${3:-}" \
    '{cwd:$cwd,session_id:"t",tool_name:"Edit",tool_input:{file_path:$f}} + (if $a == "" then {} else {agent_type:$a} end)'
}

@test "plugin installé : Edit d'un de ses scripts refusé à la session principale" {
  guard "$(edit_abs "$REPO" "$INSTALLED/scripts/guard.sh")"
  is_denied
  [[ "$output" == *"ne se modifie pas depuis une session"* ]]
  [[ "$output" == *"$INSTALLED"* ]]
}

@test "plugin installé : refusé aussi à un sous-agent et malgré NABC_ALLOW_ACCEPTANCE_EDIT" {
  guard "$(edit_abs "$REPO" "$INSTALLED/hooks/hooks.json" nabc-dev:code-implementer)"
  is_denied
  NABC_ALLOW_ACCEPTANCE_EDIT=1 run bash "$GUARD" <<<"$(edit_abs "$REPO" "$INSTALLED/scripts/lib.sh")"
  is_denied
}

@test "plugin installé : écritures shell refusées (sed -i, redirection, rm, cp)" {
  for c in "sed -i 's/exit 2/exit 0/' $INSTALLED/scripts/guard.sh" \
           "echo '{}' > $INSTALLED/hooks/hooks.json" \
           "rm -rf $INSTALLED" \
           "cp /tmp/x.sh $INSTALLED/scripts/guard.sh"; do
    guard "$(bash_in "$REPO" "$c")"
    is_denied
  done
}

@test "plugin installé : chemin relatif depuis le dossier du plugin reconnu" {
  guard "$(bash_in "$INSTALLED" "sed -i 's/a/b/' scripts/guard.sh")"
  is_denied
}

@test "plugin installé : les lectures et l'exécution restent permises" {
  for c in "cat $INSTALLED/scripts/guard.sh" "grep -rn deny $INSTALLED/scripts" \
           "bash $INSTALLED/scripts/session-start.sh --env-only < /dev/null"; do
    guard "$(bash_in "$REPO" "$c")"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
  done
}

@test "plugin installé : verrouillé aussi dans un projet sans configuration nabc-dev" {
  BARE="$TMP/bare"; mkdir -p "$BARE"; git -C "$BARE" init -q
  guard "$(edit_abs "$BARE" "$INSTALLED/scripts/guard.sh")"
  is_denied
  guard "$(bash_in "$BARE" "sed -i 's/a/b/' $INSTALLED/scripts/guard.sh")"
  is_denied
  guard "$(bash_in "$BARE" 'git push --no-verify')"   # the other rules still need a config
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "source du plugin dans le dépôt courant (--plugin-dir) : modifiable" {
  SRC_ROOT="$(git -C "$PLUGIN_ROOT" rev-parse --show-toplevel)"
  run bash "$SCRIPTS/guard.sh" <<<"$(edit_abs "$SRC_ROOT" "$PLUGIN_ROOT/scripts/guard.sh")"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "source du plugin vue depuis un autre projet : verrouillée" {
  run bash "$SCRIPTS/guard.sh" <<<"$(edit_abs "$REPO" "$PLUGIN_ROOT/scripts/guard.sh")"
  is_denied
}
