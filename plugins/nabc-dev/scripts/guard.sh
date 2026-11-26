#!/usr/bin/env bash
# PreToolUse guard: blocks verification bypasses, pushes to protected branches,
# project-blocked commands, edits outside each agent's allowed scope, and any
# write into the installed plugin itself (in every project, configured or not).
# shellcheck source=lib.sh
source "$(dirname "$0")/lib.sh"
# Fail closed: if this script crashes, the tool call is blocked (exit 2).
trap 'journal guard-crash "ligne $LINENO"; echo "nabc-dev guard.sh a échoué (ligne $LINENO) : action bloquée par sécurité." >&2; exit 2' ERR

TOOL="$(field '.tool_name')"
AGENT="$(field '.agent_type')"   # e.g. "nabc-dev:code-implementer" inside a subagent
AGENT="${AGENT##*:}"

# The plugin in service (its hooks constrain the agents) is read-only for them.
# It is the cache copy, or the source itself when the marketplace is a local
# directory (loaded in place). Exception: that root inside the current git
# repository, i.e. working on the plugin from its own repo (tests, git apply).
PLUGIN_ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
PLUGIN_LOCKED=true
# A real git toplevel only: outside git, ROOT falls back to the cwd, and a cd
# into the installed copy would otherwise unlock it.
GIT_ROOT="$(git -C "$CWD" rev-parse --show-toplevel 2>/dev/null || true)"
if [[ -n "$GIT_ROOT" && ( "$PLUGIN_ROOT" == "$GIT_ROOT" || "$PLUGIN_ROOT" == "$GIT_ROOT"/* ) ]]; then
  PLUGIN_LOCKED=false
fi

ACC=""
if has_config; then
  # Errors inside <(...) do not trigger ERR: validate the config explicitly
  jq empty "$CONFIG" 2>/dev/null || { journal config-invalid "$CONFIG"; echo "nabc-dev : $CONFIG est invalide, action bloquée par sécurité." >&2; exit 2; }
  ACC="$(cfg '.paths.acceptance_tests')"
  ACC="${ACC%/}"
fi

ACCEPTANCE_RULE="Les tests d'acceptance encodent la spec validée : ils se modifient via /nabc-dev:acceptance."
OPT_IN="Pour une correction manuelle supervisée, Antoine quitte Claude puis tape dans son terminal (pas dans la conversation), depuis la racine du dépôt ($ROOT) : NABC_ALLOW_ACCEPTANCE_EDIT=1 claude --continue"

# Glob from the config -> anchored regex. "**/" = zero or more directories,
# "**" = anything, "*" and "?" stay within one path segment.
glob_regex() {
  local g="$1" r="" c i=0
  while (( i < ${#g} )); do
    c="${g:i:1}"
    if [[ "${g:i:3}" == "**/" ]]; then r+="(.*/)?"; i=$(( i + 3 )); continue; fi
    if [[ "${g:i:2}" == "**" ]]; then r+=".*"; i=$(( i + 2 )); continue; fi
    case "$c" in
      '*') r+='[^/]*' ;;
      '?') r+='[^/]' ;;
      '.'|'^'|'$'|'+'|'('|')'|'{'|'}'|'|'|'['|']'|\\) r+="\\$c" ;;
      *) r+="$c" ;;
    esac
    i=$(( i + 1 ))
  done
  printf '^%s$' "$r"
}

# Acceptance tooling (paths.acceptance_support): helpers, not scenarios
in_support() {
  local g re
  while read -r g; do
    [[ -z "$g" ]] && continue
    re="$(glob_regex "$g")"
    [[ "$1" =~ $re ]] && return 0
  done < <(cfg '.paths.acceptance_support[]?')
  return 1
}

# Same rule for Edit/Write/MultiEdit and for shell writes. $1: path from the root.
guard_acceptance() {
  [[ -n "$ACC" && ( "$1" == "$ACC" || "$1" == "$ACC"/* ) ]] || return 0
  case "$AGENT" in
    "")
      # Main thread: real payloads carry no agent_type. Acceptance scenarios are
      # written by test-writer only; a supervised manual fix needs an opt-in
      # set by the human when launching Claude, which Claude cannot set itself.
      # Their tooling (paths.acceptance_support) stays editable here.
      in_support "$1" && return 0
      if [[ "${NABC_ALLOW_ACCEPTANCE_EDIT:-}" != "1" ]]; then
        # Read by stop-gate.sh: a red gate after this refusal is a dead end
        echo "$1" >> "$STATE_DIR/$SESSION_ID.acceptance_denied"
        deny "$ACCEPTANCE_RULE ($1) $OPT_IN" acceptance-main "$1"
      fi
      ;;
    code-implementer|code-refactorer)
      deny "Les tests d'acceptance encodent la spec validée : $AGENT ne peut pas les modifier ($1). Si la spec est fausse, arrête-toi et signale-le." acceptance-agent "$1"
      ;;
  esac
  return 0
}

guard_plugin() { # absolute path
  if $PLUGIN_LOCKED && [[ "$1" == "$PLUGIN_ROOT" || "$1" == "$PLUGIN_ROOT"/* ]]; then
    deny "Le plugin nabc-dev en service ($PLUGIN_ROOT) ne se modifie pas depuis une session d'un autre projet : la modification échapperait à ses tests et à la décision d'Antoine (et une copie du cache serait écrasée à la mise à jour). Si le plugin te semble en défaut, signale-le avec feedback.sh (commande dans le contexte de session) ; la correction se fait depuis le dépôt du plugin, avec /nabc-dev:improve." plugin-lock "$1"
  fi
  return 0
}

# Every write target, from Edit/Write or from the shell. $1: absolute path.
guard_target() {
  guard_plugin "$1"
  if [[ -n "$ACC" ]]; then guard_acceptance "$(relpath "$1")"; fi
  return 0
}

# Shell word (as typed in a command) -> absolute path, resolved from the Bash cwd
shell_path() {
  local t="${1//\"/}"
  t="${t//\'/}"
  # shellcheck disable=SC2088 # matching a literal tilde typed in the command
  [[ "$t" == "~" || "$t" == "~/"* ]] && t="$HOME${t:1}"
  [[ "$t" == /* ]] || t="$CWD/$t"
  realpath -m -- "$t"
}
guard_shell_word() { guard_target "$(shell_path "$1")"; }

# Best-effort detection of shell writes (acceptance tests, installed plugin): redirections
# (>, >>, &>, >|), tee, sed/perl -i, cp (destination), mv, rm, git checkout /
# restore / rm / mv. Paths are judged from the Bash cwd, so a "cd" earlier in
# the same command can cause a wrong refusal or a missed write. Not detected:
# paths built from variables, interpreters (php -r, python -c), wrappers (xargs, sail
# exec), whole-tree operations (git checkout <branch>, git stash, reset --hard).
guard_shell_writes() {
  # Heredoc bodies are data (commit messages, scripts fed to an interpreter):
  # only the command lines are analysed.
  local cmdlines
  cmdlines="$(awk '
    skip { t = $0; if (strip) sub(/^\t+/, "", t); if (t == delim) skip = 0; next }
    match($0, /<<-?[[:space:]]*["\047]?[A-Za-z_][A-Za-z0-9_]*/) {
      d = substr($0, RSTART, RLENGTH); strip = (d ~ /^<<-/)
      sub(/^<<-?[[:space:]]*["\047]?/, "", d); delim = d; skip = 1
    }
    { print }' <<<"$1")"
  # A redirection operator starts a word: "a>b" inside a quoted string is not one
  local rest="$cmdlines" re='(^|[[:space:]])[0-9]*&?>>?\|?[[:space:]]*([^[:space:]<>&|;()]+)'
  while [[ "$rest" =~ $re ]]; do
    guard_shell_word "${BASH_REMATCH[2]}"
    rest="${rest#*"${BASH_REMATCH[0]}"}"
  done

  local seg words cmd i w inplace args
  while IFS= read -r seg; do
    read -ra words <<<"$seg" || true
    i=0
    # Skip env assignments and simple wrappers
    while (( i < ${#words[@]} )); do
      w="${words[i]#[(\{]}"
      if [[ "$w" =~ ^[A-Za-z_][A-Za-z0-9_]*= || "$w" =~ ^(sudo|env|command|exec|time|nohup)$ || -z "$w" ]]; then
        i=$(( i + 1 ))
      else
        break
      fi
    done
    (( i < ${#words[@]} )) || continue
    cmd="$(basename -- "${words[i]#[(\{]}")"
    args=()
    inplace=false
    for w in "${words[@]:i+1}"; do
      case "$w" in
        --in-place*) inplace=true ;;
        --*) ;;
        -*) [[ "$w" =~ ^-[^-]*i ]] && inplace=true ;;
        *\>*) ;;   # redirection, handled above
        *) args+=("$w") ;;
      esac
    done
    (( ${#args[@]} > 0 )) || continue
    case "$cmd" in
      sed|perl) if $inplace; then for w in "${args[@]}"; do guard_shell_word "$w"; done; fi ;;
      tee|mv|rm) for w in "${args[@]}"; do guard_shell_word "$w"; done ;;
      cp)
        for (( j = i + 1; j < ${#words[@]}; j++ )); do
          case "${words[j]}" in
            -t) guard_shell_word "${words[j+1]:-}" ;;
            --target-directory=*) guard_shell_word "${words[j]#*=}" ;;
          esac
        done
        guard_shell_word "${args[-1]}"
        ;;
      git)
        if [[ " ${args[*]} " =~ [[:space:]](checkout|restore|rm|mv)[[:space:]] ]]; then
          for w in "${args[@]}"; do guard_shell_word "$w"; done
        fi
        ;;
    esac
  done < <(sed -E 's/&&|\|\||;|\|/\n/g' <<<"$cmdlines")
  return 0
}

if [[ "$TOOL" == "Bash" ]]; then
  CMD="$(field '.tool_input.command')"
  guard_shell_writes "$CMD"
  has_config || exit 0
  # "git [options] <sub>" where options may sit between git and the subcommand
  git_sub() { [[ "$CMD" =~ (^|[;\&|[:space:]\(])git([[:space:]]+[^;\&|]*)?[[:space:]]+$1([[:space:]]|$) ]]; }

  if [[ "$CMD" =~ --no-verify ]] || { git_sub commit && [[ "$CMD" =~ [[:space:]]-[a-zA-Z]*n[a-zA-Z]*([[:space:]]|$) ]]; }; then
    deny "Interdit : contourner les vérifications (--no-verify). Corrige la cause." no-verify "$CMD"
  fi

  if git_sub push; then
    current="$(git -C "$ROOT" branch --show-current 2>/dev/null || true)"
    while read -r b; do
      [[ -z "$b" ]] && continue
      if [[ "$current" == "$b" || "$CMD" =~ (^|[[:space:]:])"$b"([[:space:]]|$) ]]; then
        deny "Push vers la branche protégée '$b' interdit. Pousse une branche de travail ; la fusion est humaine." protected-push "$CMD"
      fi
    done < <(cfg '.git.protected_branches[]')
  fi

  while read -r re; do
    if [[ -n "$re" && "$CMD" =~ $re ]]; then
      deny "Commande bloquée par la configuration du projet : $re" blocked-command "$CMD"
    fi
  done < <(cfg '.git.blocked_commands[]')
  exit 0
fi

# Edit / Write / MultiEdit
FILE="$(field '.tool_input.file_path')"
[[ -z "$FILE" ]] && exit 0
guard_target "$(realpath -m -- "$FILE")"
has_config || exit 0
REL="$(relpath "$FILE")"

case "$AGENT" in
  test-writer)
    in_tests=false
    while read -r d; do
      if [[ -n "$d" && "$REL" == "$d"/* ]]; then in_tests=true; fi
    done < <(cfg '.paths.test_dirs[]')
    $in_tests || deny "Le code de production est la source de vérité : test-writer ne modifie que les fichiers de test." test-writer-scope "$REL"
    ;;
esac
exit 0
