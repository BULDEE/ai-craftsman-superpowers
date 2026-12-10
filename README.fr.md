<div align="center">

<a href="https://ai-craftsman.dev">
  <img src="https://raw.githubusercontent.com/BULDEE/ai-craftsman-superpowers/main/.github/assets/github-banner.png" alt="AI Craftsman Superpowers - un prompt demande, ceci impose" width="100%">
</a>

[🇬🇧 English](README.md) | 🇫🇷 **Français**

[![Version](https://img.shields.io/github/v/release/BULDEE/ai-craftsman-superpowers?label=version)](CHANGELOG.md)
[![CI](https://img.shields.io/github/actions/workflow/status/BULDEE/ai-craftsman-superpowers/ci.yml?label=CI)](.github/workflows/ci.yml)
[![License](https://img.shields.io/badge/License-Apache%202.0-blue.svg)](LICENSE)

<p>
  <a href="#claude-code"><img src="https://raw.githubusercontent.com/BULDEE/ai-craftsman-superpowers/main/.github/assets/hosts/claude-code.svg" width="48" height="48" alt="Claude Code"></a>&nbsp;&nbsp;&nbsp;
  <a href="#codex"><img src="https://raw.githubusercontent.com/BULDEE/ai-craftsman-superpowers/main/.github/assets/hosts/codex.svg" width="48" height="48" alt="Codex"></a>&nbsp;&nbsp;&nbsp;
  <a href="#grok"><img src="https://raw.githubusercontent.com/BULDEE/ai-craftsman-superpowers/main/.github/assets/hosts/grok.svg" width="48" height="48" alt="Grok"></a>&nbsp;&nbsp;&nbsp;
  <a href="#hermes"><img src="https://raw.githubusercontent.com/BULDEE/ai-craftsman-superpowers/main/.github/assets/hosts/hermes.svg" width="48" height="48" alt="Hermes"></a>&nbsp;&nbsp;&nbsp;
  <a href="#kimi"><img src="https://raw.githubusercontent.com/BULDEE/ai-craftsman-superpowers/main/.github/assets/hosts/kimi.svg" width="48" height="48" alt="Kimi"></a>
</p>

[![Claude Code](https://img.shields.io/badge/Claude%20Code-%E2%89%A52.1.218-blueviolet)](#claude-code)
[![Codex](https://img.shields.io/badge/dynamic/json?url=https%3A%2F%2Fraw.githubusercontent.com%2FBULDEE%2Fai-craftsman-superpowers%2Fmain%2Fhooks%2Fhost-capabilities.json&query=%24.hosts.codex.version&prefix=v&label=Codex%20qualified&color=412991)](docs/guides/codex-quickstart.md)
[![Grok](https://img.shields.io/badge/dynamic/json?url=https%3A%2F%2Fraw.githubusercontent.com%2FBULDEE%2Fai-craftsman-superpowers%2Fmain%2Fhooks%2Fhost-capabilities.json&query=%24.hosts.grok.version&prefix=v&label=Grok%20qualified&color=000000)](docs/guides/grok-quickstart.md)
[![Kimi](https://img.shields.io/badge/dynamic/json?url=https%3A%2F%2Fraw.githubusercontent.com%2FBULDEE%2Fai-craftsman-superpowers%2Fmain%2Fhooks%2Fhost-capabilities.json&query=%24.hosts.kimi.version&prefix=v&label=Kimi%20qualified&color=1E6FFF)](docs/guides/kimi-quickstart.md)
[![Hermes](https://img.shields.io/badge/Hermes-native%20plugin-6f42c1)](docs/guides/hermes-quickstart.md)

**Votre agent écrit le code. Vos règles d'architecture décident de ce qui atterrit.**

Pour les équipes qui font tourner des agents de code sur une base où une
violation de couche coûte plus cher que la fonctionnalité elle-même.

[Installation](#installation) •
[Dix premières minutes](#vos-dix-premières-minutes) •
[Commandes](#commandes) •
[Exemples](examples/) •
[Hôtes](#support-des-hôtes) •
[Docs](https://ai-craftsman.dev/docs)

</div>

---

## Un prompt demande. Ceci impose.

Vous pouvez écrire « toujours des classes final » dans votre `CLAUDE.md` ou
votre `AGENTS.md`. Le modèle va s'y tenir, jusqu'à ce que le contexte se
remplisse, que la tâche s'allonge, ou qu'arrive le dixième fichier d'un
refactor. Les instructions se dégradent. Ce n'est pas un problème de
discipline, c'est un problème d'architecture : rien dans la boucle ne vérifie.

Craftsman met la vérification dans la boucle. Les mêmes règles tournent en
hooks sur chaque écriture, en garde-fou dans votre CI, et comme critères lus
par un agent relecteur. Les violations de couche et l'absence de
`strict_types` sont refusées avant que l'écriture atterrisse, le reste est
rendu directement au modèle comme un constat auquel il doit répondre, et la
même règle fait échouer votre pipeline si elle atteint une pull request.

## Voyez-le refuser

Le modèle tente d'écrire une entité qui importe depuis la couche
infrastructure. Le fichier n'atteint jamais votre disque :

<img src="https://raw.githubusercontent.com/BULDEE/ai-craftsman-superpowers/main/.github/assets/craftsman-demo.gif" alt="Le hook pre-write refuse une entité domaine qui importe l'infrastructure, puis accepte le fichier corrigé" width="100%">

<details>
<summary>La même exécution, en texte</summary>

```console
$ ./check.sh User.before.php.txt /srv/app/src/Domain/User/User.php

🚫 BLOCKED by AI Craftsman - 2 violation(s) detected before write:
  ✗ LAYER001: Domain imports Infrastructure - DDD layer violation
  ✗ PHP001: Missing declare(strict_types=1) in class file
Fix these before writing. Use // craftsman-ignore: <RULE_ID> to suppress.
exit=2
```

Ce n'est pas une maquette : l'enregistrement fait passer deux fichiers d'essai
dans `hooks/pre-write-check.sh` et montre ce qui en sort. Le code de sortie 2
est le refus.

</details>

## Installation

> [!WARNING]
> N'installez ce plugin que depuis les sources officielles ci-dessous. Ne faites
> pas confiance aux forks, miroirs ou copies « améliorées » distribués ailleurs.
> Étapes de vérification : [SECURITY.md](SECURITY.md#pre-installation-verification).

Choisissez votre hôte. Chaque bloc est complet : après lui, le garde-fou
refuse les mauvaises écritures.

### Claude Code

```bash
/plugin marketplace add BULDEE/ai-craftsman-superpowers
/plugin install craftsman@ai-craftsman-superpowers
# redémarrez Claude Code, puis :
/craftsman:setup --quick
```

### Codex

```bash
codex plugin marketplace add BULDEE/ai-craftsman-superpowers
codex plugin add craftsman@ai-craftsman-superpowers
codex    # puis /hooks : relisez et approuvez les handlers craftsman
```

Installer n'approuve pas les hooks : tant que vous ne les avez pas relus dans
`/hooks`, ils sont chargés et ne tournent pas. Détail et limites :
[guide Codex](docs/guides/codex-quickstart.md).

### Grok

```bash
git clone https://github.com/BULDEE/ai-craftsman-superpowers ~/src/ai-craftsman-superpowers
bash ~/src/ai-craftsman-superpowers/bin/craftsman-grok-install
```

Grok n'exécute aucun des hooks embarqués d'un plugin dans un processus frais :
l'installeur écrit donc aussi le garde-fou global `~/.grok/hooks/craftsman.json`
(la même écriture que `craftsman-ci export --target grok-hooks --into ~/.grok/hooks`).
Relancez-le pour mettre à jour. Détail et limites :
[guide Grok](docs/guides/grok-quickstart.md).

### Hermes

```bash
git clone https://github.com/BULDEE/ai-craftsman-superpowers ~/.hermes/plugins/craftsman
hermes plugins enable craftsman
```

Le garde-fou s'applique à la conclusion : l'agent ne peut pas conclure un tour
de code qui laisse des violations critiques. Détail :
[guide Hermes](docs/guides/hermes-quickstart.md).

### Kimi

```bash
git clone https://github.com/BULDEE/ai-craftsman-superpowers ~/src/ai-craftsman-superpowers
kimi-daimon kimi-plugin register-personal ~/src/ai-craftsman-superpowers \
  --share-dir "$HOME/Library/Application Support/kimi-desktop/daimon-share"
# puis page Plugins → onglet Personnel → ＋ installer (sans redémarrage)
```

Le `kimi.plugin.json` à la racine est le manifeste natif : le démon exécute
les hooks du plugin avec `KIMI_PLUGIN_ROOT` défini et refuse les écritures
non conformes au `PreToolUse`, la seule porte bloquante que Kimi honore pour
les appels d'outils. Détail et limites :
[guide Kimi](docs/guides/kimi-quickstart.md).

### Vérifier que ça marche

Lancez `/craftsman:healthcheck` (sur Grok : `/healthcheck`), ou depuis un
shell `bash <racine du plugin>/bin/craftsman-healthcheck --report`. Chaque
ligne qui n'est pas `ok` nomme la commande qui la corrige.

Prérequis et installation depuis un clone local : [guide d'installation](docs/getting-started/installation.md).

## Vos dix premières minutes

**1. Configurer** (lit votre dépôt, ne pose aucune question) :

```text
/craftsman:setup --quick
```

**2. Le voir refuser.** Demandez exprès quelque chose que les règles
interdisent :

```text
Create src/Domain/Order/Order.php, a class that uses App\Infrastructure\Doctrine\OrderRepository.
```

L'écriture est refusée avant le disque, `LAYER001` parmi les raisons, et le
modèle réécrit la classe derrière une interface de repository dans le domaine.
Cet aller-retour, c'est le produit.

**3. Piloter une fonctionnalité vous-même, avec deux portes** (vous approuvez
le plan, puis vous acceptez la preuve) :

```text
/craftsman:workflow
I need to add a forgot password feature.
```

**4. Prouver avant de dire que c'est fini :**

```text
/craftsman:verify
```

Vous ne voulez qu'une étape du cycle ? `/craftsman:design` (modélisation DDD),
`/craftsman:debug` (investigation systématique), `/craftsman:challenge` (revue
d'architecture). Nouveau dans la méthodologie ? Le
[guide débutant](docs/guides/beginner.md) parcourt le DDD avec des exemples
commentés.

## La revue sémantique est opt-in

La revue sémantique headless (`agent_hooks` : le vérificateur DDD à chaque
écriture, la revue finale en fin de tour, le contexte Sentry, le panel de
design) est désactivée par défaut. Mesurée, elle n'avait pas mérité d'être
active par défaut : en 30 jours, 2 156 exécutions, 3 avec un constat
(0,14 %), 14,4 s par exécution en moyenne et 8,6 h au total. Dans le benchmark
de résultat, elle pesait 22 % du coût (3,60 sur 16,36 USD), et aucun constat
n'a atteint l'agent en 70 exécutions. Le moteur de règles, les analyseurs
statiques et la porte de fin de tour fonctionnent tous sans elle.

Pour l'activer :

- **Claude Code** : passez l'option de plugin `agent_hooks` à true (`/config`).
- **Codex et les hôtes sans options de plugin** : dans
  `~/.claude/.craft-config.yml`,

  ```yaml
  hooks:
    agent_hooks: true
  ```

La référence des plugins indique que Claude Code exporte
`CLAUDE_PLUGIN_OPTION_<KEY>` vers les hooks pour chaque option, et qu'un
`default` est la valeur utilisée quand l'utilisateur ne fournit rien. Elle ne
dit pas explicitement qu'une option jamais réglée est exportée avec sa valeur
par défaut. Si c'est le cas, l'option de plugin l'emporte toujours sous Claude
Code : activez donc la revue avec l'option. Le fichier global la commande là
où il n'y a pas d'option de plugin. Elle pourra redevenir active par défaut
quand elle signalera la variante known-bad de chaque tâche classée du
benchmark de résultat (`tests/core/test-agent-hooks.sh` nomme cet ensemble).

## Support des hôtes

Cinq hôtes, un seul moteur. Ce que chaque hôte charge et observe est mesuré
sur la vraie CLI et consigné dans
[`hooks/host-capabilities.json`](hooks/host-capabilities.json) (provenance :
[`tests/fixtures/hosts/PROVENANCE.md`](tests/fixtures/hosts/PROVENANCE.md)).

Par hôte, ce qui est chargé et ce qui est observé : [le tableau des hôtes](docs/guides/how-it-works.md#host-support) (en anglais).

Sur tous les hôtes, le garde-fou juge les outils d'écriture de l'hôte. Un
fichier écrit par une commande shell que lance le modèle (`printf > file`,
`sed -i`, un script) n'est pas contrôlé avant le disque : la CI
(`ci/craftsman-ci.sh`) le rattrape. Le hook pre-push ne lit aucun fichier et
se contente d'avertir quand la session n'a jamais été vérifiée. Seul Hermes
refuse un push tant qu'une conclusion n'est pas passée sur l'arbre publié. GitHub Copilot
a un adaptateur pour son contrat de hooks documenté. Aucune surface Copilot
n'est encore qualifiée, donc pas de badge.

## Commandes

Quinze commandes ne démarrent que si vous les tapez. Sept (`challenge`,
`debug`, `test`, `team`, `rag`, `mlops`, `agent-design`) peuvent être lancées
par le modèle quand le contexte s'y prête. Chaque commande a un exemple
commenté avec sa sortie attendue : [COMMANDS-QUICK-REF.md](COMMANDS-QUICK-REF.md).

## Tous les langages, tous les frameworks

Chaque pack livré qui porte un langage juge ses propres fichiers sur tous les
projets : PHP, TypeScript et JavaScript, Python, Go, Rust et Bash. Le réglage
`stack` étiquette le setup, il n'active ni ne désactive aucune règle d'un pack
livré. Les règles de craft PHP (types stricts, `final`, pas de setters, horloge
injectée, pas de `catch` vide) s'appliquent de la même façon sur Symfony,
Laravel, Slim ou du PHP sans framework, et les règles de couches lisent votre
namespace racine dans `composer.json` et ne se déclenchent que là où une couche
Domain ou Application existe. La profondeur Symfony (Doctrine, API Platform,
Messenger) s'ajoute par-dessus, en connaissances, en relecteurs et en
templates. Deux comportements de règle connaissent Doctrine. La [FAQ](FAQ.md)
les nomme.

## Pour aller plus loin

Les pages ci-dessous sont en anglais.

| | |
|---|---|
| [Comment ça marche](docs/guides/how-it-works.md) | Les huit sections ci-dessous sur une seule page, et le [tableau des hôtes](docs/guides/how-it-works.md#host-support). |
| [Face à ce que vous avez déjà](docs/guides/how-it-works.md#against-what-you-already-have) | Craftsman face à un fichier d'instructions seul, et face à un linter en CI. |
| [Ce qu'il fait vraiment](docs/guides/how-it-works.md#what-it-actually-does) | Il bloque, il apprend, il prouve, et sept autres mécanismes. Le coût d'un hook est mesuré par `tests/perf/test-hook-latency.sh`. |
| [Moteur de règles](docs/guides/how-it-works.md#rules-engine) | Surcharger n'importe quelle règle par projet ou par répertoire. |
| [Intégration CI/CD](docs/guides/how-it-works.md#cicd-integration) | Le même garde-fou dans GitHub Actions, GitLab CI, Bitbucket Pipelines et Jenkins. |
| [Coût et confidentialité](docs/guides/how-it-works.md#cost-and-privacy) | Ce qui coûte, ce qui quitte votre machine, ce qu'un dépôt cloné peut exécuter. |
| [Limites connues](docs/guides/how-it-works.md#known-limitations) | Ce qui est refusé par conception, et ce qui n'est pas encore couvert. |
| [Avec le plugin Superpowers](docs/guides/how-it-works.md#using-with-the-superpowers-plugin) | Superpowers orchestre le workflow, Craftsman impose la qualité à l'intérieur. |
| [Philosophie](docs/guides/how-it-works.md#philosophy) | Concevoir avant de coder, tests d'abord, pragmatisme plutôt que dogmatisme. |
| [Commandes et exemples](COMMANDS-QUICK-REF.md) | Chaque commande, qui la lance, et un exemple commenté avec sa sortie attendue. |
| Guides [Codex](docs/guides/codex-quickstart.md), [Grok](docs/guides/grok-quickstart.md), [Hermes](docs/guides/hermes-quickstart.md) | Installation, vérification, limites et désinstallation par hôte. |
| [Décisions d'architecture](docs/adr/) | Chaque choix de conception majeur. Commencez par [ADR-0016](docs/adr/0016-v4-clean-break-native-first.md) et [ADR-0029](docs/adr/0029-host-adapter-contract.md) (adaptateurs d'hôtes, un seul cœur). |
| [Bundle de connaissances](knowledge/) | La méthodologie est livrée comme bundle [Open Knowledge Format](https://github.com/GoogleCloudPlatform/knowledge-catalog) : du Markdown versionné dans git. Zéro embedding, zéro index, zéro service externe. |
| [Pour les non-développeurs](docs/guides/for-non-developers.md) | Ce que fait ce plugin, en langage clair, et les trois questions à poser à votre équipe. |
| [Bonnes pratiques CLAUDE.md](docs/guides/claude-md-best-practices.md) | Ce qui a sa place dans votre fichier global, dans votre fichier projet, et ce que le plugin doit porter à la place. |
| [Référence des hooks](docs/reference/hooks.md) | Chaque hook, code de sortie et identifiant de règle. |
| [Migration](MIGRATION.md) | Changements cassants entre versions majeures. |
| [Référence des agents](docs/reference/agents.md) | Chaque agent derrière les commandes. |
| [Cohabiter avec Ponytail](docs/guides/with-ponytail.md) | Installé à côté de Ponytail ? Ce qui tient, ce qui tire dans l'autre sens et ce que cela coûte. |
| [FAQ](FAQ.md) et [TROUBLESHOOTING.md](TROUBLESHOOTING.md) | Les questions fréquentes, et que faire quand quelque chose ne se charge pas. |
| [Contributeurs et sponsors](docs/contributors.md) | Qui construit le plugin et qui le sponsorise. |

## Contribution

Les contributions sont bienvenues : commencez par [CONTRIBUTING.md](CONTRIBUTING.md) et les [good first issues](https://github.com/BULDEE/ai-craftsman-superpowers/labels/good%20first%20issue).
`bash tests/run-tests.sh` lance toute la suite.

## Support

[Discord](https://discord.gg/eBpgHAGu) •
[Issues](https://github.com/BULDEE/ai-craftsman-superpowers/issues) •
[Discussions](https://github.com/BULDEE/ai-craftsman-superpowers/discussions) •
[Changelog](CHANGELOG.md)

Apache License 2.0, voir [LICENSE](LICENSE).

---

<div align="center">

**Si Craftsman a refusé une écriture que vous auriez mergée, mettez une étoile.**
<br>
C'est la seule métrique que ce projet collecte.

<br>

Forgé par [Alexandre Mallet](https://github.com/woprrr) · Sponsorisé par [BULDEE](https://buldee.com) & [M.A. LucasFireDev](https://www.malucasfire.dev)

[ai-craftsman.dev](https://ai-craftsman.dev)

</div>
