<div align="center">

<a href="https://ai-craftsman.dev">
  <img src="https://raw.githubusercontent.com/BULDEE/ai-craftsman-superpowers/main/.github/assets/github-banner.png" alt="AI Craftsman Superpowers - a prompt asks, this enforces" width="100%">
</a>

🇬🇧 **English** | [🇫🇷 Français](README.fr.md)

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

**Your agent writes the code. Your architecture rules decide what lands.**

For teams running coding agents on a codebase where a layer violation costs
more than the feature does.

[Install](#install) •
[First ten minutes](#your-first-ten-minutes) •
[Commands](#commands) •
[Examples](examples/) •
[Hosts](#host-support) •
[Docs](https://ai-craftsman.dev/docs)

</div>

---

## A prompt asks. This enforces.

You can write "always use final classes" in your `CLAUDE.md` or `AGENTS.md`.
The model will follow it, until the context fills up, or the task gets long,
or the tenth file of a refactor. Instructions decay. That is not a discipline
problem, it is an architecture problem: nothing in the loop is checking.

Craftsman puts the check in the loop. The same rules run as hooks on every
write, as a gate in your CI, and as the criteria a reviewer agent reads. Layer
violations and missing `strict_types` are refused before the write lands,
everything else is handed straight back to the model as a finding it has to
answer for, and the same rule fails your pipeline if it reaches a pull request.

## See it refuse

The model tries to write an entity that imports from the infrastructure layer.
The file never reaches your disk:

<img src="https://raw.githubusercontent.com/BULDEE/ai-craftsman-superpowers/main/.github/assets/craftsman-demo.gif" alt="The pre-write hook refusing a domain entity that imports infrastructure, then passing the corrected file" width="100%">

<details>
<summary>The same run as text</summary>

```console
$ ./check.sh User.before.php.txt /srv/app/src/Domain/User/User.php

🚫 BLOCKED by AI Craftsman - 2 violation(s) detected before write:
  ✗ LAYER001: Domain imports Infrastructure - DDD layer violation
  ✗ PHP001: Missing declare(strict_types=1) in class file
Fix these before writing. Use // craftsman-ignore: <RULE_ID> to suppress.
exit=2
```

Not a mockup: the recording pipes two fixtures through `hooks/pre-write-check.sh`
and shows whatever it returns. Exit code 2 is the refusal.

</details>

## Install

> [!WARNING]
> Only install this plugin from the official sources below. Do not trust forks,
> mirrors, or "improved" copies distributed elsewhere. Verification steps:
> [SECURITY.md](SECURITY.md#pre-installation-verification).

Pick your host. Each block is complete: after it, the gate refuses bad writes.

### Claude Code

```bash
/plugin marketplace add BULDEE/ai-craftsman-superpowers
/plugin install craftsman@ai-craftsman-superpowers
# restart Claude Code, then:
/craftsman:setup --quick
```

### Codex

```bash
codex plugin marketplace add BULDEE/ai-craftsman-superpowers
codex plugin add craftsman@ai-craftsman-superpowers
codex    # then /hooks: review and trust the craftsman handlers
```

Installing does not trust the hooks: until you review them in `/hooks`, they
load and do not run. Detail and limits: [Codex quickstart](docs/guides/codex-quickstart.md).

### Grok

```bash
git clone https://github.com/BULDEE/ai-craftsman-superpowers ~/src/ai-craftsman-superpowers
bash ~/src/ai-craftsman-superpowers/bin/craftsman-grok-install
```

Grok runs none of a plugin's bundled hooks on a fresh process, so the
installer also writes the global gate `~/.grok/hooks/craftsman.json` (the
same write as `craftsman-ci export --target grok-hooks --into ~/.grok/hooks`).
Run it again to upgrade. Detail and limits: [Grok quickstart](docs/guides/grok-quickstart.md).

### Hermes

```bash
git clone https://github.com/BULDEE/ai-craftsman-superpowers ~/.hermes/plugins/craftsman
hermes plugins enable craftsman
```

The gate applies at the conclusion: the agent cannot conclude a coding turn
that leaves critical violations. Detail: [Hermes quickstart](docs/guides/hermes-quickstart.md).

### Kimi

```bash
git clone https://github.com/BULDEE/ai-craftsman-superpowers ~/src/ai-craftsman-superpowers
kimi-daimon kimi-plugin register-personal ~/src/ai-craftsman-superpowers \
  --share-dir "$HOME/Library/Application Support/kimi-desktop/daimon-share"
# then Plugins page → Personal tab → ＋ install (no restart)
```

The root-level `kimi.plugin.json` is the native manifest: the daemon runs the
plugin's hooks with `KIMI_PLUGIN_ROOT` set and refuses bad writes at
`PreToolUse`, the one blocking gate Kimi honours for tool calls. Detail and
limits: [Kimi quickstart](docs/guides/kimi-quickstart.md).

### Check it worked

Run `/craftsman:healthcheck` (on Grok: `/healthcheck`), or from a shell
`bash <plugin root>/bin/craftsman-healthcheck --report`. Every row that is not
`ok` names the command that fixes it.

Requirements and a local-clone install: [Installation guide](docs/getting-started/installation.md).

## Your first ten minutes

**1. Configure** (reads your repository, asks nothing):

```text
/craftsman:setup --quick
```

**2. Watch it refuse.** Ask for something the rules forbid, on purpose:

```text
Create src/Domain/Order/Order.php, a class that uses App\Infrastructure\Doctrine\OrderRepository.
```

The write is refused before disk, `LAYER001` among the reasons, and the model
rewrites the class behind a repository interface in the domain. That round trip is the
product.

**3. Drive a feature yourself, with two gates** (you approve the plan, then
you accept the evidence):

```text
/craftsman:workflow
I need to add a forgot password feature.
```

**4. Prove it before you call it done:**

```text
/craftsman:verify
```

Want only one step of the cycle? `/craftsman:design` (DDD modeling),
`/craftsman:debug` (systematic investigation), `/craftsman:challenge`
(architecture review). New to the methodology? The
[Beginner Guide](docs/guides/beginner.md) walks through DDD with worked
examples.

## The semantic review is opt-in

The headless semantic review (`agent_hooks`: the DDD verifier on each write,
the final review at the end of a turn, the Sentry context, the design panel)
is off by default. Measured, it had not earned its default: in 30 days it ran
2,156 times and found something 3 times (0.14%), for 14.4 s per run on
average and 8.6 h in total. In the outcome benchmark it was 22% of the cost
(3.60 of 16.36 USD), and no finding reached the agent in 70 runs. The rules
engine, the static analysers and the end-of-turn gate all run without it.

To turn it on:

- **Claude Code**: set the `agent_hooks` plugin option to true (`/config`).
- **Codex and hosts without plugin options**: in `~/.claude/.craft-config.yml`,

  ```yaml
  hooks:
    agent_hooks: true
  ```

The plugins reference says Claude Code exports `CLAUDE_PLUGIN_OPTION_<KEY>` to
hooks for every option, and that a `default` is the value used when the user
provides nothing. It does not say outright that an option you never set is
exported with its default. If it is, the plugin option always wins under
Claude Code, so turn the review on there with the option. The global file
switches it where there is no plugin option. It may default to on again once
it flags the known-bad variant of every classed outcome task
(`tests/core/test-agent-hooks.sh` names that set).

## Host support

Five hosts, one engine. What each host loads and observes is measured on the
real CLI and recorded in [`hooks/host-capabilities.json`](hooks/host-capabilities.json)
(provenance: [`tests/fixtures/hosts/PROVENANCE.md`](tests/fixtures/hosts/PROVENANCE.md)).

Per host, what loads and what is observed: [the host support table](docs/guides/how-it-works.md#host-support).

On every host, the gate judges the host's write tools. A file written by a
shell command the model runs (`printf > file`, `sed -i`, a script) is not
gated before disk: CI (`ci/craftsman-ci.sh`) catches it. The pre-push hook
reads no file and only warns when the session was never verified; Hermes alone
refuses a push until a passing conclusion on the tree it publishes.
GitHub Copilot has an adapter for its documented hook contract; no Copilot
surface is qualified yet, so it has no badge.

## Commands

Fifteen commands start only when you type them. Seven (`challenge`, `debug`,
`test`, `team`, `rag`, `mlops`, `agent-design`) may be started by the model
when the context matches. Every command has a worked example with its expected
output: [COMMANDS-QUICK-REF.md](COMMANDS-QUICK-REF.md).

## Any language, any framework

Every shipped pack that owns a language judges its own files on every
project: PHP, TypeScript and JavaScript, Python, Go, Rust and Bash. The `stack`
setting labels the setup; it switches no shipped pack's rule on or off. The PHP
craft rules (strict types, `final`, no setters, an injected clock, no empty
`catch`) hold the same way on Symfony, Laravel, Slim or plain PHP, and the
layer rules read your root namespace from `composer.json` and only fire where a
Domain or Application layer exists. Symfony depth (Doctrine, API Platform,
Messenger) comes on top as knowledge, reviewers and templates. Two rule
behaviours know Doctrine; the [FAQ](FAQ.md) names them.

## Going deeper

| | |
|---|---|
| [How it works](docs/guides/how-it-works.md) | The eight sections below on one page, and the [host support table](docs/guides/how-it-works.md#host-support). |
| [Against what you already have](docs/guides/how-it-works.md#against-what-you-already-have) | Craftsman next to an instructions file alone, and next to a linter in CI. |
| [What it actually does](docs/guides/how-it-works.md#what-it-actually-does) | It blocks, it learns, it proves, and seven more mechanisms. What a hook costs is measured by `tests/perf/test-hook-latency.sh`. |
| [Rules Engine](docs/guides/how-it-works.md#rules-engine) | Override any rule per project or per directory. |
| [CI/CD Integration](docs/guides/how-it-works.md#cicd-integration) | The same gate in GitHub Actions, GitLab CI, Bitbucket Pipelines and Jenkins. |
| [Cost and Privacy](docs/guides/how-it-works.md#cost-and-privacy) | What costs money, what leaves your machine, what a cloned repository may run. |
| [Known Limitations](docs/guides/how-it-works.md#known-limitations) | What is refused by design, and what is not covered yet. |
| [Using with the Superpowers Plugin](docs/guides/how-it-works.md#using-with-the-superpowers-plugin) | Superpowers orchestrates the workflow, Craftsman enforces quality inside it. |
| [Philosophy](docs/guides/how-it-works.md#philosophy) | Design before code, test-first, pragmatism over dogmatism. |
| [Commands and examples](COMMANDS-QUICK-REF.md) | Every command, who starts it, and a worked example with expected output. |
| [Codex](docs/guides/codex-quickstart.md), [Grok](docs/guides/grok-quickstart.md), [Hermes](docs/guides/hermes-quickstart.md) quickstarts | Install, verify, limits and uninstall per host. |
| [Architecture decisions](docs/adr/) | Every major design choice. Start with [ADR-0016](docs/adr/0016-v4-clean-break-native-first.md) and [ADR-0029](docs/adr/0029-host-adapter-contract.md) (host adapters, one core). |
| [Knowledge bundle](knowledge/) | The methodology ships as an [Open Knowledge Format](https://github.com/GoogleCloudPlatform/knowledge-catalog) bundle: plain Markdown, versioned in git. Zero embeddings, zero index, zero external service. |
| [For non-developers](docs/guides/for-non-developers.md) | What this plugin does, in plain language, and the three questions worth asking your team. |
| [CLAUDE.md guidance](docs/guides/claude-md-best-practices.md) | What belongs in your global file, your project file, and what the plugin should own instead. |
| [Hooks reference](docs/reference/hooks.md) | Every hook, exit code and rule ID. |
| [Migration](MIGRATION.md) | Breaking changes across major versions. |
| [Agents Reference](docs/reference/agents.md) | Every agent behind the commands. |
| [Running with Ponytail](docs/guides/with-ponytail.md) | Installed next to Ponytail? What holds, what pulls the other way and what it costs. |
| [FAQ](FAQ.md) and [TROUBLESHOOTING.md](TROUBLESHOOTING.md) | Common questions, and what to do when something does not load. |
| [Contributors and sponsors](docs/contributors.md) | Who builds the plugin and who sponsors it. |

## Contributing

Contributions welcome: start with [CONTRIBUTING.md](CONTRIBUTING.md) and the [good first issues](https://github.com/BULDEE/ai-craftsman-superpowers/labels/good%20first%20issue).
`bash tests/run-tests.sh` runs the whole suite.

## Support

[Discord](https://discord.gg/eBpgHAGu) •
[Issues](https://github.com/BULDEE/ai-craftsman-superpowers/issues) •
[Discussions](https://github.com/BULDEE/ai-craftsman-superpowers/discussions) •
[Changelog](CHANGELOG.md)

Apache License 2.0, see [LICENSE](LICENSE).

---

<div align="center">

**If Craftsman refused a write you would have merged, star the repository.**
<br>
It is the only metric this project collects.

<br>

Forged by [Alexandre Mallet](https://github.com/woprrr) · Sponsored by [BULDEE](https://buldee.com) & [M.A. LucasFireDev](https://www.malucasfire.dev)

[ai-craftsman.dev](https://ai-craftsman.dev)

</div>
