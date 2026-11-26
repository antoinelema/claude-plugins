---
name: improve
description: Trier le journal d'amélioration du plugin nabc-dev (frictions relevées par les hooks, défauts signalés par les agents) et corriger le plugin dans sa source, point par point, après validation d'Antoine. À lancer depuis le dépôt du plugin.
disable-model-invocation: true
---
# Améliorer nabc-dev à partir de son journal

Le plugin ne se modifie jamais lui-même : les hooks et les agents **signalent**, Antoine **tranche**, la correction se fait dans la **source** du plugin, sous ses tests. Un agent qui a buté sur un verrou proposera presque toujours de le desserrer ; ce n'est une bonne correction que si Antoine le décide.

Journal : `${CLAUDE_PLUGIN_DATA}/feedback.jsonl` (une ligne par entrée), décisions : `${CLAUDE_PLUGIN_DATA}/feedback-triage.jsonl`. Ne les modifie qu'avec le script :

```bash
FB="${CLAUDE_PLUGIN_ROOT}/scripts/feedback.sh"
bash "$FB" --data "${CLAUDE_PLUGIN_DATA}" summary   # entrées non triées, regroupées
bash "$FB" --data "${CLAUDE_PLUGIN_DATA}" pending   # les mêmes, en JSON
bash "$FB" --data "${CLAUDE_PLUGIN_DATA}" mark --verdict <corrigé|rejeté|doublon|attendu> [--ref <commit>] [--note "<pourquoi>"] <id>...
```

## Étapes

1. **Lieu.** Vérifie que le dossier courant est la source du plugin (`plugins/nabc-dev/.claude-plugin/plugin.json` dans le dépôt git courant). Sinon, arrête-toi : la copie installée (`${CLAUDE_PLUGIN_ROOT}`) est verrouillée et une correction faite ailleurs serait perdue.
2. **Lire.** `summary`, puis `pending` pour le détail. Rien à trier → dis-le et arrête-toi.
3. **Qualifier chaque groupe**, avec ses preuves (identifiants, dates, projets, extraits) :
   - **défaut du plugin** : règle qui bloque à tort, trou dans un verrou, message inutilisable, boucle de la gate sans issue, plantage d'un hook ;
   - **protection attendue** : le refus a fait son travail (push sur `main`, `--no-verify`) → verdict `attendu`, sauf s'il se répète au point de révéler un besoin ;
   - **mauvaise configuration d'un projet** : la correction est dans le `.claude/nabc.json` du projet, pas dans le plugin ;
   - **doublon** d'un point déjà tranché.
   Quand c'est possible, confronte au réel : transcripts du projet (`~/.claude/projects/<projet>/*.jsonl`), sortie réelle de la gate, payloads réels. Un signalement d'agent est une hypothèse, pas un fait.
4. **Proposer, puis attendre.** Pour chaque défaut : la cause, la correction minimale, le test bats qui échouerait sans elle, et ce qu'elle change pour les projets. Pour chaque rejet : la raison. **Arrête-toi et attends la décision d'Antoine, point par point.** Ce que tu ne peux pas trancher se signale, ne se choisit pas.
5. **Corriger ce qui est validé**, selon les règles du dépôt : test bats qui échoue d'abord, puis le changement ; `shellcheck -x -P scripts scripts/*.sh` et `bats tests/` verts ; README et CHANGELOG à jour ; un commit conventionnel par point, en français, qui cite la mesure qui l'a motivé.
6. **Marquer.** `mark --verdict corrigé --ref <commit>` pour chaque entrée corrigée ; `rejeté`, `doublon` ou `attendu` avec `--note` pour les autres. Une entrée non tranchée reste dans le journal.
7. **Rendre compte** : entrées traitées par verdict, commits, ce qui n'a pas pu être vérifié. Rappelle que la copie installée ne change qu'après la mise à jour du plugin.
