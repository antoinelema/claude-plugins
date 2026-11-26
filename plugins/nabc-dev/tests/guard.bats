load test_helper
setup() { common_setup; }
teardown() { common_teardown; }

@test "bloque git commit --no-verify et indique de corriger la cause" {
  run bash "$SCRIPTS/guard.sh" <<<"$(bash_input 'git commit --no-verify -m wip')"
  [ "$status" -eq 0 ]
  is_denied
  [[ "$output" == *"Corrige la cause"* ]]
}

@test "bloque git commit -n (alias de --no-verify)" {
  run bash "$SCRIPTS/guard.sh" <<<"$(bash_input 'git commit -nm wip')"
  is_denied
}

@test "laisse passer un commit normal" {
  run bash "$SCRIPTS/guard.sh" <<<"$(bash_input 'git commit -m "feat: x"')"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "bloque git push depuis la branche protégée courante" {
  run bash "$SCRIPTS/guard.sh" <<<"$(bash_input 'git push')"
  is_denied
}

@test "bloque git push explicite vers une branche protégée" {
  git -C "$REPO" checkout -qb feat-x
  run bash "$SCRIPTS/guard.sh" <<<"$(bash_input 'git push origin feat-x:production')"
  is_denied
}

@test "bloque git -C dir push depuis main" {
  run bash "$SCRIPTS/guard.sh" <<<"$(bash_input "git -C $REPO push origin")"
  is_denied
}

@test "autorise le push d'une branche de travail" {
  git -C "$REPO" checkout -qb feat-x
  run bash "$SCRIPTS/guard.sh" <<<"$(bash_input 'git push -u origin feat-x')"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "bloque une commande listée dans blocked_commands" {
  run bash "$SCRIPTS/guard.sh" <<<"$(bash_input 'netlify deploy --prod --dir dist')"
  is_denied
}

@test "l'implémenteur ne touche pas aux tests d'acceptance" {
  run bash "$SCRIPTS/guard.sh" <<<"$(edit_input nabc-dev:code-implementer tests/Acceptance/Story153Test.php)"
  is_denied
}

@test "le refactoreur ne touche pas aux tests d'acceptance" {
  run bash "$SCRIPTS/guard.sh" <<<"$(edit_input nabc-dev:code-refactorer tests/Acceptance/Story153Test.php)"
  is_denied
}

@test "l'implémenteur peut modifier le domaine" {
  run bash "$SCRIPTS/guard.sh" <<<"$(edit_input nabc-dev:code-implementer app/__Domain__/Post/Post.php)"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "le test-writer ne modifie pas le code de production" {
  run bash "$SCRIPTS/guard.sh" <<<"$(edit_input nabc-dev:test-writer app/__Domain__/Post/Post.php)"
  is_denied
}

@test "le test-writer écrit dans les tests d'acceptance" {
  run bash "$SCRIPTS/guard.sh" <<<"$(edit_input nabc-dev:test-writer tests/Acceptance/Story153Test.php)"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "la session principale ne modifie pas les tests d'acceptance" {
  run bash "$SCRIPTS/guard.sh" <<<"$(edit_input '' tests/Acceptance/Story153Test.php)"
  is_denied
  [[ "$output" == *"NABC_ALLOW_ACCEPTANCE_EDIT=1"* ]]
}

@test "le refus donne la commande de relance exacte, à taper dans le terminal depuis la racine" {
  run bash "$SCRIPTS/guard.sh" <<<"$(edit_input '' tests/Acceptance/Story153Test.php)"
  is_denied
  [[ "$output" == *"NABC_ALLOW_ACCEPTANCE_EDIT=1 claude --continue"* ]]
  [[ "$output" == *"terminal (pas dans la conversation)"* ]]
  [[ "$output" == *"racine du dépôt ($REPO)"* ]]
}

@test "la session principale modifie les tests d'acceptance avec l'accord explicite" {
  NABC_ALLOW_ACCEPTANCE_EDIT=1 run bash "$SCRIPTS/guard.sh" <<<"$(edit_input '' tests/Acceptance/Story153Test.php)"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "l'accord explicite ne lève pas la restriction de l'implémenteur" {
  NABC_ALLOW_ACCEPTANCE_EDIT=1 run bash "$SCRIPTS/guard.sh" <<<"$(edit_input nabc-dev:code-implementer tests/Acceptance/Story153Test.php)"
  is_denied
}

@test "la session principale reste libre hors des tests d'acceptance" {
  run bash "$SCRIPTS/guard.sh" <<<"$(edit_input '' app/__Domain__/Post/Post.php)"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "payload réel : la session principale, sans clé agent_type, est bloquée" {
  run bash "$SCRIPTS/guard.sh" <<<"$(real_payload pretooluse-write-main-thread)"
  is_denied
}

@test "payload réel : l'implémenteur est bloqué sur les tests d'acceptance" {
  run bash "$SCRIPTS/guard.sh" <<<"$(real_payload pretooluse-write-code-implementer)"
  is_denied
}

@test "payload réel : le test-writer est bloqué sur le code de production" {
  run bash "$SCRIPTS/guard.sh" <<<"$(real_payload pretooluse-write-test-writer)"
  is_denied
}

@test "config illisible : l'action est bloquée (fail closed)" {
  echo '{ invalide' >"$REPO/.claude/nabc.json"
  run bash "$SCRIPTS/guard.sh" <<<"$(bash_input 'ls')"
  [ "$status" -eq 2 ]
}

# --- Écritures shell dans les tests d'acceptance (session principale) ---

denied_cmd() { run bash "$SCRIPTS/guard.sh" <<<"$(bash_input "$1")"; is_denied; }
allowed_cmd() {
  run bash "$SCRIPTS/guard.sh" <<<"$(bash_input "$1")"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "shell : sed -i sur un test d'acceptance est bloqué, avec la même dérogation" {
  denied_cmd "sed -i 's/a/b/' tests/Acceptance/PasswordReset/Support/Device.php"
  [[ "$output" == *"NABC_ALLOW_ACCEPTANCE_EDIT=1 claude --continue"* ]]
  [[ "$output" == *"tests/Acceptance/PasswordReset/Support/Device.php"* ]]
}

@test "shell : sed -i.bak, sed -Ei et --in-place sont bloqués" {
  denied_cmd "sed -i.bak 's/a/b/' tests/Acceptance/X.php"
  denied_cmd "sed -Ei 's/a/b/' tests/Acceptance/X.php"
  denied_cmd "sed --in-place 's/a/b/' tests/Acceptance/X.php"
  denied_cmd "perl -pi -e 's/a/b/' tests/Acceptance/X.php"
}

@test "shell : redirections > >> &> vers un test d'acceptance bloquées" {
  denied_cmd 'echo x > tests/Acceptance/X.php'
  denied_cmd 'echo x >>tests/Acceptance/X.php'
  denied_cmd 'make 2>&1 &> "tests/Acceptance/log.txt"'
  denied_cmd "cat > tests/Acceptance/X.php <<'EOF'
<?php
EOF"
}

@test "shell : tee, mv, rm vers les tests d'acceptance bloqués" {
  denied_cmd 'echo x | tee -a tests/Acceptance/X.php'
  denied_cmd 'mv tests/Acceptance/X.php /tmp/X.php'
  denied_cmd 'rm -rf tests/Acceptance'
  denied_cmd 'ls && rm tests/Acceptance/X.php'
}

@test "shell : cp bloqué seulement quand la destination est un test d'acceptance" {
  denied_cmd 'cp /tmp/X.php tests/Acceptance/X.php'
  denied_cmd 'cp -t tests/Acceptance /tmp/X.php'
  allowed_cmd 'cp tests/Acceptance/X.php /tmp/X.php'
}

@test "shell : git checkout / restore d'un fichier d'acceptance bloqués" {
  denied_cmd 'git checkout -- tests/Acceptance/X.php'
  denied_cmd 'git checkout HEAD~1 tests/Acceptance/X.php'
  denied_cmd 'git restore --source=HEAD tests/Acceptance/X.php'
  denied_cmd 'git -C . restore tests/Acceptance'
}

@test "shell : chemin absolu ou relatif au cwd d'un sous-dossier reconnu" {
  denied_cmd "sed -i 's/a/b/' $REPO/tests/Acceptance/X.php"
  mkdir -p "$REPO/tests"
  run bash "$SCRIPTS/guard.sh" <<<"$(jq -nc --arg cwd "$REPO/tests" '{cwd:$cwd,session_id:"t",tool_name:"Bash",tool_input:{command:"rm Acceptance/X.php"}}')"
  is_denied
}

@test "shell : les lectures des tests d'acceptance restent permises" {
  allowed_cmd 'cat tests/Acceptance/X.php'
  allowed_cmd 'grep -rn foo tests/Acceptance'
  allowed_cmd 'sed -n 1,80p tests/Acceptance/X.php'
  allowed_cmd 'vendor/bin/phpunit tests/Acceptance 2>&1 | tail -40'
  allowed_cmd 'vendor/bin/phpunit --filter X tests/Acceptance > /tmp/out.txt'
  allowed_cmd 'git diff tests/Acceptance'
  allowed_cmd 'git checkout -b feat-x'
}

@test "shell : écrire hors des tests d'acceptance reste permis" {
  allowed_cmd "sed -i 's/a/b/' tests/Feature/X.php"
  allowed_cmd 'echo x > app/X.php'
  allowed_cmd 'rm -rf storage/logs/*.log'
}

@test "shell : la dérogation NABC_ALLOW_ACCEPTANCE_EDIT=1 vaut aussi pour le shell" {
  NABC_ALLOW_ACCEPTANCE_EDIT=1 run bash "$SCRIPTS/guard.sh" <<<"$(bash_input "sed -i 's/a/b/' tests/Acceptance/X.php")"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

bash_agent_input() { # agent command
  jq -nc --arg cwd "$REPO" --arg a "$1" --arg c "$2" \
    '{cwd:$cwd,session_id:"t",agent_type:$a,tool_name:"Bash",tool_input:{command:$c}}'
}

@test "shell : l'implémenteur est bloqué même avec la dérogation" {
  NABC_ALLOW_ACCEPTANCE_EDIT=1 run bash "$SCRIPTS/guard.sh" <<<"$(bash_agent_input nabc-dev:code-implementer 'rm tests/Acceptance/X.php')"
  is_denied
  [[ "$output" == *"code-implementer ne peut pas"* ]]
}

@test "shell : le test-writer écrit dans les tests d'acceptance" {
  run bash "$SCRIPTS/guard.sh" <<<"$(bash_agent_input nabc-dev:test-writer 'mv tests/Acceptance/A.php tests/Acceptance/B.php')"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "shell : sans paths.acceptance_tests, aucune écriture shell n'est bloquée" {
  set_cfg 'del(.paths.acceptance_tests)'
  allowed_cmd 'rm -rf tests/Acceptance'
}

# Faux positifs relevés en rejouant les commandes Bash réelles de prospecto (2026-11-26)
@test "shell : un '>' dans une chaîne n'est pas une redirection (XML dans un script)" {
  allowed_cmd "python3 -c \"s.replace(a, '<directory>tests/Acceptance</directory>')\""
}

@test "shell : le corps d'un heredoc n'est pas analysé (message de commit, script)" {
  allowed_cmd "git commit -q -F - <<'EOF'
test: rm tests/Acceptance/X.php devenu inutile
EOF"
  allowed_cmd "python3 - <<'PY'
open('phpunit.xml').read()
s = '<directory>tests/Acceptance</directory>'
PY
ls"
}

@test "shell : une écriture après la fin du heredoc reste détectée" {
  denied_cmd "cat <<'EOF' > /tmp/x
contenu
EOF
rm tests/Acceptance/X.php"
}

# --- paths.acceptance_support : outillage des tests d'acceptance ---

support_cfg() { set_cfg '.paths.acceptance_support = ["tests/Acceptance/**/Support/**"]'; }

@test "support : la session principale modifie un fichier d'aide sans la dérogation" {
  support_cfg
  run bash "$SCRIPTS/guard.sh" <<<"$(edit_input '' tests/Acceptance/PasswordReset/Support/Device.php)"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "support : ** couvre zéro dossier (tests/Acceptance/Support/…)" {
  support_cfg
  run bash "$SCRIPTS/guard.sh" <<<"$(edit_input '' tests/Acceptance/Support/AsksLeLimier.php)"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "support : la session principale modifie un fichier d'aide par le shell" {
  support_cfg
  allowed_cmd "sed -i 's/now()/\$this->clock->now()/' tests/Acceptance/PasswordReset/Support/Device.php"
}

@test "support : un scénario reste verrouillé pour la session principale" {
  support_cfg
  run bash "$SCRIPTS/guard.sh" <<<"$(edit_input '' tests/Acceptance/PasswordReset/OtherDevicesTest.php)"
  is_denied
  denied_cmd "sed -i 's/a/b/' tests/Acceptance/PasswordReset/OtherDevicesTest.php"
}

@test "support : un dossier qui contient seulement « Support » dans son nom reste verrouillé" {
  support_cfg
  run bash "$SCRIPTS/guard.sh" <<<"$(edit_input '' tests/Acceptance/SupportTicketsTest.php)"
  is_denied
}

@test "support : l'implémenteur et le refactoreur restent bloqués sur l'outillage" {
  support_cfg
  run bash "$SCRIPTS/guard.sh" <<<"$(edit_input nabc-dev:code-implementer tests/Acceptance/PasswordReset/Support/Device.php)"
  is_denied
  run bash "$SCRIPTS/guard.sh" <<<"$(bash_agent_input nabc-dev:code-refactorer 'rm tests/Acceptance/PasswordReset/Support/Device.php')"
  is_denied
}

@test "support : sans la clé, un fichier d'aide reste verrouillé (comportement inchangé)" {
  run bash "$SCRIPTS/guard.sh" <<<"$(edit_input '' tests/Acceptance/PasswordReset/Support/Device.php)"
  is_denied
}

# --- Note de refus lue par stop-gate.sh (impasse) ---
note() { cat "$CLAUDE_PLUGIN_DATA/sessions/t.acceptance_denied"; }

@test "refus à la session principale : le fichier refusé est noté pour la gate" {
  run bash "$SCRIPTS/guard.sh" <<<"$(edit_input '' tests/Acceptance/PasswordReset/OtherDevicesTest.php)"
  is_denied
  run bash "$SCRIPTS/guard.sh" <<<"$(bash_input "sed -i 's/a/b/' tests/Acceptance/X.php")"
  is_denied
  [ "$(note)" = "tests/Acceptance/PasswordReset/OtherDevicesTest.php
tests/Acceptance/X.php" ]
}

@test "pas de note sans refus : dérogation, outillage, sous-agent" {
  NABC_ALLOW_ACCEPTANCE_EDIT=1 run bash "$SCRIPTS/guard.sh" <<<"$(edit_input '' tests/Acceptance/X.php)"
  set_cfg '.paths.acceptance_support = ["tests/Acceptance/**/Support/**"]'
  run bash "$SCRIPTS/guard.sh" <<<"$(edit_input '' tests/Acceptance/A/Support/D.php)"
  run bash "$SCRIPTS/guard.sh" <<<"$(edit_input nabc-dev:code-implementer tests/Acceptance/X.php)"
  is_denied
  [ ! -e "$CLAUDE_PLUGIN_DATA/sessions/t.acceptance_denied" ]
}
