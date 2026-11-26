#!/usr/bin/env bash
# Improvement journal of the plugin: frictions logged by the hooks, defects
# reported by the agents, triage decided by Antoine (/nabc-dev:improve).
# Single writer of $DATA/feedback.jsonl and $DATA/feedback-triage.jsonl.
# Dependencies: bash, jq, git. Not a hook: it reads its arguments, not stdin.
#
#   feedback.sh add --source <s> --rule <r> [--agent A] [--session S] [--project P] [--detail D]
#   feedback.sh report [--agent A] "<constat>"          (agents: suspected plugin defect)
#   feedback.sh summary                                  (untreated entries, grouped)
#   feedback.sh pending                                  (untreated entries, JSON lines)
#   feedback.sh mark --verdict <corrigé|rejeté|doublon|attendu> [--ref R] [--note N] <id>...
#
# --data DIR (any subcommand) sets the data directory; default $CLAUDE_PLUGIN_DATA.
# No data directory → refusal (exit 1): a journal written to a guessed place
# would be lost for the triage.
set -euo pipefail

die() { echo "feedback.sh : $1" >&2; exit 1; }

DATA="${CLAUDE_PLUGIN_DATA:-}"
args=()
while (( $# )); do
  case "$1" in
    --data) DATA="${2:-}"; shift 2 ;;
    *) args+=("$1"); shift ;;
  esac
done
set -- "${args[@]+"${args[@]}"}"
[[ -n "$DATA" ]] || die "dossier de données inconnu (--data ou CLAUDE_PLUGIN_DATA)."
mkdir -p "$DATA"
JOURNAL="$DATA/feedback.jsonl"
TRIAGE="$DATA/feedback-triage.jsonl"
MAX_MESSAGE=1000
MAX_DETAIL=200

# Minimisation: long opaque strings (tokens, keys) are masked, details truncated.
# "/" is not part of a masked run, so long file paths stay readable; newlines
# become spaces so that one entry stays one line in the summary.
redact() { tr '\n\t' '  ' <<<"$1" | sed -E 's/[A-Za-z0-9_+=-]{32,}/***/g; s/ +$//' | head -c "$2"; }

new_id() { printf '%s-%04x%04x' "$(date -u +%Y%m%dT%H%M%SZ)" "$RANDOM" "$RANDOM"; }

append() { # source rule agent session project detail message
  jq -nc --arg id "$(new_id)" --arg ts "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --arg source "$1" --arg rule "$2" --arg agent "$3" --arg session "$4" \
    --arg project "$5" --arg detail "$6" --arg message "$7" \
    '{id:$id,ts:$ts,source:$source,rule:$rule,agent:$agent,session:$session,project:$project,detail:$detail,message:$message}' \
    >>"$JOURNAL"
}

current_project() { git rev-parse --show-toplevel 2>/dev/null || pwd; }

pending() {
  [[ -f "$JOURNAL" ]] || return 0
  if [[ -f "$TRIAGE" ]]; then
    jq -c --slurpfile t "$TRIAGE" '($t | map(.id)) as $done | select(.id as $i | $done | index($i) | not)' "$JOURNAL"
  else
    cat "$JOURNAL"
  fi
}

cmd="${1:-}"; shift || true
case "$cmd" in
  add)
    source="" rule="" agent="" session="" project="" detail=""
    while (( $# )); do
      case "$1" in
        --source) source="${2:-}"; shift 2 ;;
        --rule) rule="${2:-}"; shift 2 ;;
        --agent) agent="${2:-}"; shift 2 ;;
        --session) session="${2:-}"; shift 2 ;;
        --project) project="${2:-}"; shift 2 ;;
        --detail) detail="${2:-}"; shift 2 ;;
        *) die "option inconnue pour add : $1" ;;
      esac
    done
    [[ -n "$source" && -n "$rule" ]] || die "add demande --source et --rule."
    append "$source" "$rule" "$agent" "$session" "${project:-$(current_project)}" "$(redact "$detail" "$MAX_DETAIL")" ""
    ;;
  report)
    agent=""
    if [[ "${1:-}" == "--agent" ]]; then agent="${2:-}"; shift 2; fi
    message="$*"
    [[ -n "${message//[[:space:]]/}" ]] || die "constat vide. Usage : feedback.sh report [--agent <nom>] \"<constat>\""
    (( ${#message} <= MAX_MESSAGE )) || die "constat trop long (${#message} caractères, $MAX_MESSAGE au plus) : résume-le."
    append agent report "$agent" "" "$(current_project)" "" "$(redact "$message" "$MAX_MESSAGE")"
    echo "Signalement enregistré dans $JOURNAL. Il sera trié par Antoine avec /nabc-dev:improve."
    ;;
  pending)
    pending
    ;;
  summary)
    p="$(pending)"
    if [[ -z "$p" ]]; then echo "Aucune entrée à trier."; exit 0; fi
    jq -rs '
      group_by([.source, .rule])
      | sort_by(-length)
      | .[]
      | "\(length) × \(.[0].source) / \(.[0].rule) — du \(map(.ts) | min) au \(map(.ts) | max)",
        "  projets : \(map(.project | split("/") | last) | unique | join(", "))",
        (.[-3:][] | "  - \(.id) \(if .message != "" then .message else .detail end)")
    ' <<<"$p"
    ;;
  mark)
    verdict="" ref="" note="" ids=()
    while (( $# )); do
      case "$1" in
        --verdict) verdict="${2:-}"; shift 2 ;;
        --ref) ref="${2:-}"; shift 2 ;;
        --note) note="${2:-}"; shift 2 ;;
        -*) die "option inconnue pour mark : $1" ;;
        *) ids+=("$1"); shift ;;
      esac
    done
    [[ "$verdict" =~ ^(corrigé|rejeté|doublon|attendu)$ ]] || die "verdict attendu : corrigé, rejeté, doublon ou attendu."
    (( ${#ids[@]} > 0 )) || die "mark demande au moins un identifiant."
    # All ids checked before anything is written: a typo marks nothing
    for id in "${ids[@]}"; do
      if ! { [[ -f "$JOURNAL" ]] && jq -e --arg id "$id" 'select(.id == $id)' "$JOURNAL" >/dev/null; }; then
        die "identifiant inconnu : $id (rien n'a été marqué)."
      fi
    done
    for id in "${ids[@]}"; do
      jq -nc --arg id "$id" --arg ts "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --arg v "$verdict" --arg ref "$ref" --arg note "$note" \
        '{id:$id,ts:$ts,verdict:$v,ref:$ref,note:$note}' >>"$TRIAGE"
    done
    echo "${#ids[@]} entrée(s) marquée(s) « $verdict »."
    ;;
  *)
    die "sous-commande attendue : add, report, summary, pending ou mark."
    ;;
esac
