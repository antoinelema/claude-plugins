# nabc-dev

```bash
/plugin marketplace add antoinelema/claude-plugins
/plugin install nabc-dev@nabc
```

Méthode de développement Not a Bad Company, partagée par tous les projets : spec BDD → tests d'acceptance écrits avant le code → plan → implémentation → vérification déterministe → revue contre la spec → livraison. La relecture et la fusion restent humaines.

Schéma d'utilisation (couches, chaîne d'une fonctionnalité, hooks, paliers de délégation) : [`docs/schema.html`](docs/schema.html), à ouvrir dans un navigateur, ou en ligne sur https://claude.ai/artifact/DFG6mnynhpQRq97zCT8xD6 (privé). À mettre à jour quand une étape, un hook ou une skill change.

Le plugin est générique : il lit la configuration de chaque projet dans `.claude/nabc.json`. Sans ce fichier, aucun hook n'agit, sauf le verrou qui protège le plugin en service de toute écriture.

## Fonctionnement

```mermaid
flowchart TD
    A(["Besoin d'Antoine"]) --> S["spec-analyst<br/>spec BDD"]
    S --> V1{{"Antoine valide la spec"}}
    V1 --> T["test-writer<br/>tests d'acceptance rouges"]
    T --> V2{{"Antoine valide les tests<br/>désormais figés"}}
    V2 --> P["implementation-planner<br/>plan fichier par fichier"]
    P --> I["code-implementer<br/>tests unitaires puis code"]
    I --> G["gate, automatique à chaque fin de tour<br/>analyse statique, règles d'architecture,<br/>tests unitaires et d'acceptance"]
    G -- rouge --> I
    G -- verte --> V["verify<br/>mutation, CRAP, E2E de référence,<br/>passage dans un vrai navigateur"]
    V -- échec --> I
    V -- OK --> R["code-reviewer<br/>diff confronté à la spec"]
    R -- constats --> F["code-refactorer"]
    F --> G
    R -- conforme --> L["finish : secrets-audit,<br/>commit, PR"]
    L --> H(["Relecture et fusion par Antoine"])

    subgraph Hooks["Hooks : garanties mécaniques à chaque étape"]
        direction LR
        SS["SessionStart<br/>état du dépôt, contexte"]
        GU["PreToolUse : guard.sh<br/>tests figés, plugin en lecture seule,<br/>--no-verify, push protégé"]
        CF["PostToolUse : check-file.sh<br/>analyse du fichier modifié"]
        SG["Stop : stop-gate.sh<br/>gate rouge : l'agent continue<br/>impasse ou épuisement : arrêt"]
    end

    subgraph Boucle["Amélioration du plugin"]
        J[("feedback.jsonl")]
        IM["/nabc-dev:improve<br/>tri point par point"]
        D{{"Antoine tranche"}}
        C["correction dans la source,<br/>bats, README, CHANGELOG"]
        J --> IM --> D --> C
    end

    GU -. refus, plantage .-> J
    SG -. impasse, épuisement .-> J
    I -. "agent : feedback.sh report" .-> J
```

Les sous-agents ne touchent jamais au contrat validé : `guard.sh` refuse toute écriture dans les tests d'acceptance hors test-writer, et le test-writer ne touche pas au code de production. Chaque refus et chaque défaut signalé par un agent alimentent le journal. Le plugin ne se corrige qu'à travers `/nabc-dev:improve`, avec la validation d'Antoine.

### Types de tests

| Type | Rôle | Écrit par / lancé par |
|---|---|---|
| Tests d'acceptance | La spec BDD traduite au niveau des cas d'usage, rouges avant le code puis figés : le contrat | `test-writer` (`/nabc-dev:acceptance`) ; gate |
| Tests unitaires | Domaine et application, écrits avant le code | `code-implementer` (`/nabc-dev:implement`) ; gate |
| Règles d'architecture | Le domaine ne dépend ni du framework ni de l'infrastructure, l'application pas de l'infrastructure (PHPat, dependency-cruiser) | `/nabc-dev:init` ; gate |
| Analyse statique | PHPStan, ESLint… | `check-file.sh` à chaque fichier modifié ; gate |
| Mutation | Les tests détectent-ils un changement du code ? (Infection, Stryker), sur le domaine et l'application | `verify`, `maintenance` |
| Score CRAP | Mesure, pas un test : complexité × manque de couverture, par méthode → couvrir ou découper | `/nabc-dev:crap`, `verify`, `maintenance` |
| E2E de référence / complets | Parcours d'un nouvel utilisateur dans un navigateur (`e2e_smoke`), suite entière (`e2e_full`) | `verify`, `maintenance`, skill `e2e` |
| Vrai navigateur | Confrontation au réel au-delà du vert | dernière étape de `verify` |

Les commandes viennent de `.claude/nabc.json` (presets dans `templates/presets/`) ; une commande vide n'est pas lancée et le rapport le dit. Les tests du plugin lui-même sont décrits dans [Tests](#tests).

## Utilisation

| Commande | Rôle |
|---|---|
| `/nabc-dev:init [stack]` | Configure un projet : `nabc.json`, `CLAUDE.md`, règle d'architecture, script gate, CI |
| `/nabc-dev:feature <besoin>` | Chaîne complète avec arrêts de validation : spec → tests d'acceptance → plan → implémentation → vérification → revue → livraison |
| `/nabc-dev:spec`, `acceptance`, `plan`, `implement`, `verify`, `review`, `finish` | Chaque étape isolée |
| `/nabc-dev:secrets-audit` | Avant un push : secrets et données personnelles sur tout le dépôt et tout l'historique (scanner, vraies valeurs du `.env`, fichiers sensibles), avec la conduite à tenir selon que la fuite est déjà publiée ou non |
| `/nabc-dev:crap [--changed]` | Score CRAP par méthode (complexité × manque de couverture), pire en tête, avec l'action : couvrir ou découper. PHP via le Clover de PHPUnit, TS/JS et autres via [crapper](https://github.com/unclebob/crapper). Appelée par `verify` (fichiers modifiés) et `maintenance` |
| `/nabc-dev:parallel <chantier>` | Lots indépendants, un worktree par agent, fusion validée lot par lot |
| `/nabc-dev:maintenance` | Session de réduction de dette (diagnostic navigateur, réparer → mesurer → couvrir → mutation → auditer → refactorer) |
| `/nabc-dev:context-audit` | Audit mensuel de `CLAUDE.md`, agents et skills du projet |
| `/nabc-dev:improve` | Depuis la source du plugin : trie le journal d'amélioration, propose correction ou rejet point par point, corrige ce qu'Antoine valide |

Les skills de workflow ne se lancent que sur demande. Seule `e2e` peut être invoquée automatiquement par Claude.

Agents (`nabc-dev:<nom>`) : `spec-analyst`, `test-writer`, `implementation-planner`, `code-implementer`, `code-reviewer`, `code-refactorer`, `doc-researcher`.

## Hooks (garanties mécaniques)

| Événement | Script | Effet |
|---|---|---|
| `SessionStart` | `session-start.sh` | Photo de l'état du dépôt, base de test par worktree, court contexte injecté |
| `CwdChanged` | `session-start.sh --env-only` | Réexporte la base de test en entrant dans un worktree |
| `PreToolUse` | `guard.sh` | Bloque `--no-verify` / `commit -n`, push sur branche protégée, `git.blocked_commands`, toute modification des tests d'acceptance hors test-writer (session principale comprise, sauf leur outillage listé dans `paths.acceptance_support`, sauf relance avec `NABC_ALLOW_ACCEPTANCE_EDIT=1 claude --continue`, tapée dans le terminal depuis la racine du dépôt — le refus donne cette commande ; jamais pour l'implémenteur et le refactoreur), le test-writer qui touche au code de production. La règle des tests d'acceptance vaut aussi pour les écritures shell (voir ci-dessous). Toute écriture dans le plugin en service (`${CLAUDE_PLUGIN_ROOT}` : la copie du cache, ou la source elle-même quand la marketplace est un dossier local, chargé en place), pour tous les agents et depuis tout autre projet, même sans `.claude/nabc.json`. Depuis le dépôt git qui contient le plugin, il reste modifiable. Plante → action bloquée |
| `PostToolUse` | `check-file.sh` | Analyse statique du fichier modifié : chaque entrée de `commands.check_files` dont le `glob` correspond (plus l'ancien couple `check_file` / `check_file_glob`) ; `{file}` = chemin absolu, `{relfile}` = chemin depuis la racine (outil en conteneur, Sail). Erreurs renvoyées à Claude |
| `Stop` | `stop-gate.sh` | Si la session a modifié le dépôt : lance `commands.gate`. Rouge → Claude continue. Après `gate.max_attempts` échecs → « intervention manuelle requise ». Rouge alors que `guard.sh` a refusé pendant ce tour une modification de test d'acceptance à la session principale → impasse : arrêt dès le premier essai, message qui nomme le fichier refusé, renvoie à `/nabc-dev:acceptance` ou à la relance `NABC_ALLOW_ACCEPTANCE_EDIT=1 claude --continue` |

Écritures shell dans `paths.acceptance_tests` : `guard.sh` bloque, avec la même règle et la même dérogation que Edit/Write, les formes courantes — redirections (`>`, `>>`, `&>`, `>|`), `tee`, `sed -i` / `perl -i`, `cp` vers ce dossier, `mv`, `rm`, `git checkout` / `restore` / `rm` / `mv` d'un de ses fichiers. Les lectures (`cat`, `grep`, `sed -n`, `phpunit tests/Acceptance`, `cp` depuis ce dossier) restent permises ; le corps d'un heredoc n'est pas analysé. Détection volontairement imparfaite : les chemins sont jugés depuis le dossier courant de la commande (un `cd` dans la même commande peut faire refuser à tort ou laisser passer) ; ne sont pas vus les chemins construits par variable, les interpréteurs (`php -r`, `python -c`), les enveloppes (`xargs`, `sail exec`) ni les opérations sur tout l'arbre (`git checkout <branche>`, `git stash`, `git reset --hard`). Le garde-fou de fond reste la revue du diff.

Dépendances : `bash`, `jq`, `git`, `realpath` (GNU coreutils). Pour `/nabc-dev:crap` : `python3` ≥ 3.10, un pilote de couverture PHP (PCOV), `uv` pour la source crapper.

## Configuration d'un projet

`.claude/nabc.json` (généré par `/nabc-dev:init` à partir d'un preset de `templates/presets/`) :

```json
{
  "stack": "laravel",
  "paths": { "specs": "docs/specs", "acceptance_tests": "tests/Acceptance", "test_dirs": ["tests", "e2e"] },
  "commands": { "check_files": [{ "glob": "\\.php$", "command": "vendor/bin/phpstan analyse --no-progress --error-format=raw {file}" }, { "glob": "\\.(ts|tsx|js|jsx)$", "command": "npx eslint --no-warn-ignored {file}" }], "gate": "composer gate && npm run gate" },
  "git": { "protected_branches": ["main", "production"], "blocked_commands": [] },
  "worktree": { "db_per_worktree": true, "db_env_var": "DB_DATABASE", "db_prefix": "testing_" },
  "gate": { "max_attempts": 3 },
  "crap": {
    "threshold": 30,
    "sources": [
      { "label": "php", "format": "clover", "command": "php -d pcov.enabled=1 vendor/bin/phpunit --coverage-clover .metrics/clover.xml", "report": ".metrics/clover.xml" },
      { "label": "js", "format": "crapper", "command": "uvx --from git+https://github.com/unclebob/crapper@<commit> crapper --root . -s resources/js", "report": ".metrics/crap.edn" }
    ]
  }
}
```

`paths.acceptance_support` (optionnel) : motifs glob, relatifs à la racine, de l'outillage des tests d'acceptance (fichiers d'aide, faux), par exemple `["tests/Acceptance/**/Support/**"]`. `**/` couvre zéro dossier ou plus, `*` reste dans un segment. La session principale modifie ces fichiers sans `NABC_ALLOW_ACCEPTANCE_EDIT` ; ils restent interdits à l'implémenteur et au refactoreur. Les scénarios gardent le verrou. Sans la clé, tout le dossier `paths.acceptance_tests` est verrouillé, comme avant.

Source `crapper` sur un front Vitest : déclarer `@vitest/coverage-v8` en devDependency **à la version exacte de Vitest**. Sans lui, crapper l'installe par `npm install --no-save --no-package-lock`, qui re-résout tout `node_modules` hors du verrou sans trace dans `git status` ; `crap.py` refuse donc la source tant qu'il manque (sortie 1). Garde-fou général : si une commande de source modifie `node_modules/.package-lock.json`, `crap.py` l'annonce et sort en 3 — lancer `npm ci` avant toute autre vérification.

## Journal d'amélioration

Le plugin ne se modifie jamais lui-même : il **signale**, Antoine **tranche**, la correction se fait dans la source, sous les tests (`/nabc-dev:improve`).

- **Capture mécanique** : chaque refus de `guard.sh` (règle : `acceptance-main`, `acceptance-agent`, `plugin-lock`, `no-verify`, `protected-push`, `blocked-command`, `test-writer-scope`), son plantage (`guard-crash`), une config illisible (`config-invalid`), l'impasse et l'épuisement de la gate (`gate-impasse`, `gate-exhausted`) ajoutent une ligne au journal.
- **Signalement des agents** : `feedback.sh report "<constat>"` quand le plugin lui-même semble en défaut. La commande exacte, avec les chemins réels, est donnée par le contexte de session (session principale) et par le prompt de chaque agent (`${CLAUDE_PLUGIN_ROOT}` et `${CLAUDE_PLUGIN_DATA}` y sont substitués ; ces variables n'existent pas dans les commandes Bash). Les agents sans Bash décrivent le défaut dans leur résumé, sous « Défaut du plugin ». Consigne, donc incomplète : la capture mécanique sert de filet.
- **Stockage** : `${CLAUDE_PLUGIN_DATA}/feedback.jsonl` (un seul journal pour tous les projets, conservé lors des mises à jour du plugin, supprimé à la désinstallation) et `feedback-triage.jsonl` (verdicts). Une ligne : identifiant, date, source, règle, agent, session, projet, détail (200 caractères au plus) ou constat (1000 au plus). Minimisation : jamais de contenu de fichier, les longues chaînes opaques (jetons, clés) sont masquées.
- **Ne bloque jamais** : un journal indisponible n'empêche ni un refus ni un arrêt.
- `scripts/feedback.sh summary | pending | mark --verdict <corrigé|rejeté|doublon|attendu> [--ref <commit>] [--note …] <id>…` ; sans dossier de données (`--data` ou `CLAUDE_PLUGIN_DATA`), refus plutôt qu'un journal écrit au hasard.

## Tests

```bash
bats tests/
shellcheck -x -P scripts scripts/*.sh
claude plugin validate . --strict
```
