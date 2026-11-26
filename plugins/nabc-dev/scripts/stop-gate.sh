#!/usr/bin/env bash
# Stop: if the session changed something, run the quality gate.
# Red → Claude must continue (exit 2). After max_attempts → let it stop.
# Red after guard.sh refused the main thread an acceptance-test edit → dead end:
# let it stop at once and tell the human how to lift the lock.
# shellcheck source=lib.sh
source "$(dirname "$0")/lib.sh"
has_config || exit 0
git -C "$ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1 || exit 0

START_FILE="$STATE_DIR/$SESSION_ID.start"
ATTEMPTS_FILE="$STATE_DIR/$SESSION_ID.attempts"
DENIED_FILE="$STATE_DIR/$SESSION_ID.acceptance_denied"   # written by guard.sh
now="$(snapshot)"

# Nothing changed since session start (or since the last green gate) → skip
if [[ -f "$START_FILE" ]]; then
  [[ "$(cat "$START_FILE")" == "$now" ]] && exit 0
elif [[ -z "$(git -C "$ROOT" status --porcelain)" ]]; then
  exit 0
fi

GATE="$(cfg '.commands.gate')"
[[ -z "$GATE" ]] && exit 0
MAX="$(cfg '.gate.max_attempts')"
MAX="${MAX:-3}"

if out="$(cd "$ROOT" && bash -c "$GATE" 2>&1)"; then
  rm -f "$ATTEMPTS_FILE" "$DENIED_FILE"
  # Green state becomes the new baseline: a later question-only turn skips the gate
  echo "$now" > "$START_FILE"
  exit 0
fi

# The lock refused a fix during this turn: sending Claude back would loop on a
# fix it is not allowed to make. The note is consumed here (one turn only).
if [[ -s "$DENIED_FILE" ]]; then
  denied="$(sort -u "$DENIED_FILE" | head -n 5 | paste -sd ',' - | sed 's/,/, /g')"
  rm -f "$ATTEMPTS_FILE" "$DENIED_FILE"
  journal gate-impasse "$denied"
  jq -nc --arg m "Gate rouge, et le verrou des tests d'acceptance a refusé une modification pendant ce tour ($denied) : la correction semble relever d'un test figé. Si la spec change : /nabc-dev:acceptance. Pour une correction manuelle supervisée : quitter Claude, puis taper dans le terminal (pas dans la conversation), depuis la racine du dépôt ($ROOT) : NABC_ALLOW_ACCEPTANCE_EDIT=1 claude --continue. Commande de la gate : $GATE" '{systemMessage:$m}'
  exit 0
fi

n=$(( $(cat "$ATTEMPTS_FILE" 2>/dev/null || echo 0) + 1 ))
if (( n >= MAX )); then
  rm -f "$ATTEMPTS_FILE"
  journal gate-exhausted "$GATE"
  jq -nc --arg m "Gate rouge après $MAX tentatives : intervention manuelle requise. Commande : $GATE" '{systemMessage:$m}'
  exit 0
fi
echo "$n" > "$ATTEMPTS_FILE"
{
  echo "Gate de qualité rouge (tentative $n/$MAX). Corrige la cause, n'affaiblis aucun test, ne touche pas aux tests d'acceptance :"
  tail -n 60 <<<"$out"
} >&2
exit 2   # Stop: Claude continues instead of stopping
