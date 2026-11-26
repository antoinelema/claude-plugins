load test_helper
setup() { common_setup; FB="$SCRIPTS/feedback.sh"; J="$CLAUDE_PLUGIN_DATA/feedback.jsonl"; }
teardown() { common_teardown; }

fb() { run bash -c 'cd "$1" && shift && bash "$@"' _ "$REPO" "$FB" "$@"; }

@test "report : le constat d'un agent est journalisé avec le projet et l'agent" {
  fb report --agent code-implementer "le refus du verrou ne nomme pas le fichier"
  [ "$status" -eq 0 ]
  [[ "$output" == *"/nabc-dev:improve"* ]]
  [ "$(jq -r '[.source,.rule,.agent,.project,.message] | join("|")' "$J")" = \
    "agent|report|code-implementer|$REPO|le refus du verrou ne nomme pas le fichier" ]
}

@test "report : constat vide refusé, rien n'est écrit" {
  fb report "   "
  [ "$status" -eq 1 ]
  [ ! -s "$J" ]
}

@test "report : constat trop long refusé" {
  fb report "$(printf 'x%.0s' {1..1001})"
  [ "$status" -eq 1 ]
  [[ "$output" == *"trop long"* ]]
}

@test "sans dossier de données : refus plutôt qu'un journal écrit au hasard" {
  unset CLAUDE_PLUGIN_DATA
  fb report "constat"
  [ "$status" -eq 1 ]
  [[ "$output" == *"dossier de données inconnu"* ]]
}

@test "--data désigne le dossier (agents : chemin substitué dans leur prompt)" {
  unset CLAUDE_PLUGIN_DATA
  fb report --data "$TMP/autre" "constat"
  [ "$status" -eq 0 ]
  [ -s "$TMP/autre/feedback.jsonl" ]
}

@test "minimisation : longue chaîne opaque masquée, détail tronqué" {
  fb add --source guard --rule protected-push --detail "curl -H 'Authorization: Bearer abcdefghijklmnopqrstuvwxyz0123456789ABCD' $(printf 'y%.0s' {1..300})"
  [ "$status" -eq 0 ]
  d="$(jq -r .detail "$J")"
  [[ "$d" != *abcdefghijklmnop* ]]
  [[ "$d" == *"***"* ]]
  [ "${#d}" -le 200 ]
}

@test "summary : regroupe par source et règle, les plus fréquents d'abord" {
  fb add --source guard --rule acceptance-main --detail tests/Acceptance/A.php
  fb add --source guard --rule acceptance-main --detail tests/Acceptance/B.php
  fb add --source stop-gate --rule gate-impasse --detail x
  fb summary
  [ "$status" -eq 0 ]
  [[ "${lines[0]}" == "2 × guard / acceptance-main"* ]]
  [[ "$output" == *"1 × stop-gate / gate-impasse"* ]]
  [[ "$output" == *"projets : repo"* ]]
}

@test "mark : une entrée triée sort du résumé, le verdict est gardé" {
  fb add --source guard --rule plugin-lock --detail a
  fb add --source guard --rule plugin-lock --detail b
  id="$(jq -r 'select(.detail=="a") | .id' "$J")"
  fb mark --verdict corrigé --ref abc1234 "$id"
  [ "$status" -eq 0 ]
  fb pending
  [ "$(jq -r .detail <<<"$output")" = b ]
  [ "$(jq -r '.verdict + "|" + .ref' "$CLAUDE_PLUGIN_DATA/feedback-triage.jsonl")" = "corrigé|abc1234" ]
}

@test "mark : un identifiant inconnu ne marque rien, même les identifiants valides" {
  fb add --source guard --rule plugin-lock --detail a
  id="$(jq -r .id "$J")"
  fb mark --verdict rejeté "$id" inexistant
  [ "$status" -eq 1 ]
  [ ! -e "$CLAUDE_PLUGIN_DATA/feedback-triage.jsonl" ]
}

@test "mark : verdict hors liste refusé" {
  fb add --source guard --rule plugin-lock --detail a
  fb mark --verdict peut-être "$(jq -r .id "$J")"
  [ "$status" -eq 1 ]
}

@test "summary : journal vide" {
  fb summary
  [ "$status" -eq 0 ]
  [ "$output" = "Aucune entrée à trier." ]
}

# Relevé en rejouant les commandes réelles de prospecto (2026-11-26) : les chemins étaient masqués
@test "minimisation : un long chemin de fichier reste lisible, une entrée tient sur une ligne" {
  fb add --source guard --rule no-verify --detail "git add app/__Infrastructure__/Persistence/OpenData/RadarMatchingService.php && git commit -q -F - <<'EOF'
fix: x
EOF"
  d="$(jq -r .detail "$J")"
  [[ "$d" == *"app/__Infrastructure__/Persistence/OpenData/RadarMatchingService.php"* ]]
  [[ "$d" != *$'\n'* ]]
}
