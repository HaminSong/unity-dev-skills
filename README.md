# unity-dev-skills

[![scaffold CI](https://github.com/HaminSong/unity-dev-skills/actions/workflows/scaffold.yml/badge.svg)](https://github.com/HaminSong/unity-dev-skills/actions/workflows/scaffold.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![Version](https://img.shields.io/badge/version-0.4.2-orange.svg)](https://github.com/HaminSong/unity-dev-skills/releases)
[![Unity 6](https://img.shields.io/badge/Unity-6-black.svg?logo=unity)](https://unity.com)
[![Claude Code plugin](https://img.shields.io/badge/Claude%20Code-plugin-D97757.svg)](https://docs.claude.com/en/docs/claude-code/plugins)

**English** | [한국어](README.ko.md)

Agent skills for building Unity games with AI coding agents. Built and tested with Claude Code; the skill format and generated files are not Claude-specific.

| Plugin | What it does |
|---|---|
| [unity-project-setup](plugins/unity-project-setup/skills/unity-project-setup/SKILL.md) | Prepares a new Unity project for development with AI coding agents: layered architecture, project settings and written ground rules, in one pass |

## unity-project-setup

**The groundwork and ground rules for handing a Unity project to AI agents.**

Agents do better work when the repository tells them where code goes, what they must not touch, how to check their own work and how to hand off to the next session. When those answers live only in someone's head, agents guess. This skill writes the answers into the project on day one, as real files: folders and assemblies that the compiler enforces, settings applied through the Editor, and a `docs/` set that agents read first and keep current.

The rules were not designed up front. Each was added after a real incident on a mobile game in development, built by one developer with several AI agents sharing the same repository and Unity Editor. [`why-these-rules.md`](plugins/unity-project-setup/skills/unity-project-setup/references/why-these-rules.md) records the incident behind each rule.

![The scaffold running in a Unity 6 project: layer folders appear, Tools > Project Setup > Apply Defaults runs, then a UI script that references Gameplay fails to compile with CS0234](media/demo.gif)

*Recorded in a live Unity 6.3 Editor on an existing project. The layer folders appear, Apply Defaults runs, then a UI script that reaches into Gameplay is stopped by the compiler.*

Ask your agent something like:

- *"Set up this Unity project — folders, assemblies, coding rules."*
- *"I just created an empty Unity project at `D:\Dev\Orbit`. Scaffold it with prefix `Orbit`."*
- *"Get this project ready for AI agents to work on in parallel."*

The agent asks a handful of questions (prefix, names, optional layers, fast Play Mode), shows a dry run, then creates:

```
Assets/
  Art/ Audio/ Data/ Materials/ Prefabs/ Scenes/ Settings/ Shaders/ ThirdParty/
  Scripts/
    Core/            Game.Core        pure C# (noEngineReferences): rules, contracts, events
      Tests/EditMode Game.Core.Tests  EventBus tests (13)
    Data/            Game.Data        ScriptableObject tuning and content
    Gameplay/        Game.Gameplay    physics, input, world, camera, audio
    UI/              Game.UI          HUD and screens — never references Gameplay
    Persistence/     Game.Persistence save I/O
    Bootstrap/       Game.Bootstrap   composition root (no singletons)
    Editor/          Game.Editor      Tools > Project Setup > Apply Defaults
docs/                index, architecture map, design + SOLID, coding rules, collaboration, workflow, task brief template
.claude/skills/ship-to-develop/       commit → merge to develop → push only after a separate OK
AGENTS.md  CLAUDE.md  .editorconfig  .gitattributes  .gitignore
```

It complements Unity's official [`unity:new-unity-project`](https://github.com/Unity-Technologies/unity-agent-plugin) skill: that one creates the project and installs packages, this one puts structure and rules on top.

## Installation

### Claude Code (plugin, recommended)

```
/plugin marketplace add HaminSong/unity-dev-skills
/plugin install unity-project-setup@unity-dev-skills
```

### Other agents (Codex and others that read `SKILL.md`)

The skill is a standard `SKILL.md` folder, so any agent that loads skills can use it:

- **Copy the folder:** put `plugins/unity-project-setup/skills/unity-project-setup/` into your agent's skills directory (for example `~/.codex/skills/` or `~/.agents/skills/`).
- **Codex plugin:** the repository also ships `.agents/plugins/marketplace.json` and `plugins/unity-project-setup/.codex-plugin/plugin.json`, the same layout Unity uses for its official plugin.

These routes follow the shared format but **have only been tested in Claude Code**. On other agents, the multiple-choice question step falls back to plain questions. The generated project works the same with any agent: it uses the cross-agent `AGENTS.md`, and the commit procedure in `.claude/skills/ship-to-develop/SKILL.md` doubles as a checklist that `AGENTS.md` points to.

### Personal skill or claude.ai

- **Personal skill:** copy the same folder into `~/.claude/skills/`. If you also install the plugin, remove the copy so the skill is not listed twice.
- **claude.ai:** zip the folder and upload it under Settings > Capabilities > Skills. The scaffold needs a local PowerShell, so the full flow runs only where the agent can execute commands on your machine.

### Requirements

- Unity 6 project with the **Test Framework** package. If it is missing, the scaffold leaves the test assembly out (it would not compile and would block the project) and says so; install the package and run the scaffold again to add the tests. Input System, uGUI/TextMeshPro and URP are optional: their assembly references are added only when installed.
- PowerShell to run `scaffold.ps1`: Windows PowerShell 5.1 (built in) or PowerShell 7 (`pwsh`) on Windows, macOS or Linux; CI checks all of them. The script runs with `-ExecutionPolicy Bypass` for that one process only and changes no machine policy.
- Optional: Git and Git LFS; [`unity-cli`](https://github.com/Unity-Technologies/unity-agent-plugin) so the agent can refresh the Editor, invoke the menu and run tests itself

## Before you use it

The skill is built for a **new or nearly empty** project. It changes how your code compiles and how the Editor behaves:

- **It always creates the full folder tree and one asmdef per layer.** All 9 `Assets/` folders and every layer assembly are created even if empty; only `Data`, `UI` and `Persistence` can be left out with `-Skip`. Unity writes a `.meta` for each folder; git tracks that `.meta` (not the empty folder), and Unity recreates the folder from it when a clone is opened. Delete the ones you don't want afterwards.
- **Assembly definitions change what can see what.**
  - If the project already has scripts of its own outside the layer folders, the scaffold counts them and the agent adds `-Adopted`: the layers are still created, but the rule docs arrive marked as adopted (existing code wins where they differ) and the naming rules stay out of `.editorconfig`.
  - Scripts left outside `Assets/Scripts/<Layer>/` still compile into `Assembly-CSharp`, and layer assemblies **cannot reference `Assembly-CSharp`** (or `Assembly-CSharp-firstpass` from `Plugins/`). Third-party assets without their own asmdef are invisible to your layered code until you give them one.
  - If a layer folder such as `Assets/Scripts/UI` already contains code the skill did not write, the scaffold stops and writes nothing — even when the asmdef names already match. Such a project takes the **existing-project path** (`-DocsOnly`): only the docs and rule files are written, nothing under `Assets/`, and the rules arrive marked as *adopted*, so the existing code wins wherever the two differ. See "Adopting in an existing project" in [`setup-decisions.md`](plugins/unity-project-setup/skills/unity-project-setup/references/setup-decisions.md).
  - An empty layer produces no DLL until it contains a script. That is normal Unity behaviour.
- **No game-specific settings are imposed.** Target platform, screen orientation, input handling (Input System, legacy Input or a plugin), color space and UI framework stay as your project has them. Apply Defaults sets only Force Text and Visible Meta Files, plus the product/company name if you give new ones (existing names are kept, so save data paths don't move).
  - **Fast Enter Play Mode is opt-in.** Domain Reload stays on (Unity's default) unless you choose fast Play Mode. If you do, static fields keep their values between Play sessions; the generated rules show how to reset them, and some third-party assets assume Domain Reload is on.
- **Git conventions are opinionated.**
  - `.gitattributes` routes binaries through **Git LFS**, so every collaborator needs Git LFS and your host's LFS quota applies. The skill runs `git lfs install --local`, which changes only this repository's config. If the repository already has binaries committed without LFS, the LFS entries are left out (they would make every such file show as modified) and the scaffold says so.
  - The generated `.gitattributes` writes its attributes out on every pattern, without `[attr]` macros: git honours macros only at the top of a repository, so a Unity project in a subfolder would get no LFS, smart merge or line-ending rules from them.
  - Scenes and prefabs are marked for Unity's smart merge (UnityYAMLMerge). Each machine must define the merge driver once, as described in the generated `docs/collaboration.md` §2a; until then git falls back to a plain text merge.
  - The docs and `ship-to-develop` assume a stable branch + `develop` flow with `feat/` branches. The stable branch name (`main`, `master`, or origin's default) is read from the repository. `ship-to-develop` commits and merges locally and **pushes only after a separate OK**. Replace them if your team works differently.
- **It never overwrites or deletes.** Existing files are skipped and reported, and a dry run comes first. When a skipped file leaves the setup incomplete (an `AGENTS.md` that does not point to the new docs, a `.gitignore` missing lines), the scaffold says what is missing so the agent merges it by hand. Settings change only when the Apply Defaults menu runs, and nothing is committed or pushed without your confirmation.

## How it lets agents work on their own

Each piece the skill lays down answers a question an agent would otherwise have to guess at or ask about:

| What an agent needs | What provides it |
|---|---|
| How an idea becomes a change | `docs/workflow.md`: proposal first, the user decides, then plan, implement, verify and update docs. Plans and research have fixed folders, names and status headers |
| Where to start | `AGENTS.md` (imported by `CLAUDE.md`) points to the `docs/` index; agents open only the documents a task needs |
| Where code goes | One folder = one layer assembly. Wrong-direction references fail to compile, so mistakes show up as compiler errors instead of review comments (see the screenshot below) |
| How to check its own work | Core is pure C#, so EditMode tests run headless. The rules require tests for every Core change, and "not verified" must be said out loud |
| How to hand off between sessions | The docs are the handoff: before finishing, agents update the docs to the current state instead of writing separate notes |
| How to work in parallel | A task brief template, one worktree per sub-task, a list of main-only files (scenes, composition root) and a file-overlap check before starting |
| How to share one Unity Editor | Check Play state first, stop your own Play session, close Prefab Mode before tests, never call `AssetDatabase.SaveAssets()` |
| How to commit safely | `ship-to-develop`: stage only your own files, test, commit, then sync `develop` without touching uncommitted work, push only with an explicit OK, never force |
| When to grow the structure | File-size limits and written growth triggers, so agents neither over-engineer nor let files bloat |

![Unity Console: error CS0234, the namespace 'Gameplay' does not exist in 'Starfall', raised by a UI script that references a Gameplay type](media/layer-violation.jpg)

*A UI script that references Gameplay doesn't compile, because the UI assembly has no reference to Gameplay.*

The documents live outside `Assets/`, so Unity never imports them:

```
docs/
  README.md               index, plus one line per design or research document (date, summary, status)
  ARCHITECTURE_MAP.md     what the code looks like today: classes per layer, flows
  architecture-design.md  why the layers are split this way, and when to grow the structure
  coding-guidelines.md    coding rules, file-size limits, Unity pitfalls
  collaboration.md        branches, commits, smart merge setup, parallel work, sharing the Editor
  workflow.md             idea → proposal → user decision → plan → change; where documents go; index rules
  tasks/TEMPLATE.md       brief for handing a task to another agent
  intent/  research/  archive/   created when first needed: dated plans, research folders, finished documents
```

`workflow.md` sets the rule at the center of handing work to agents: **a proposal never changes the game until the user decides.** Every plan and research document carries a status header (proposal → decided → in progress → applied, or rejected/superseded). The index stays one short line per document, grouped into Reference, Active and Recently applied.

They start as templates. The agent fills in only what it knows (a one-line game description, current contents), and the rules ask agents to keep the docs current from then on:
- `AGENTS.md` requires updating related docs before finishing a task.
- `ship-to-develop` updates the docs and commits them together with the code.
- `ARCHITECTURE_MAP.md` must change whenever a class is added or moved.

**What it does not do:** make agents autonomous by itself. A person still decides what to build, reviews the work and releases to `main`. The skill gives agents clear rules for the work between those decisions.

### Other details

- **Settings applied through the Editor API.** Force Text, Visible Meta Files, new product/company names if given, and, if chosen, fast Enter Play Mode are applied by an Editor menu; nothing game-specific is touched. `ProjectSettings/*.asset` files are never copied, because their format changes between Unity versions.
- **Starter code with tests.** A synchronous, allocation-free `EventBus` (subscribing or disposing from a handler is safe; disposal takes effect immediately) with 13 EditMode tests, plus a composition-root skeleton.
- **`.editorconfig` naming rules** that match the coding guidelines (`_camelCase` fields, `s_` statics, `I` interfaces).

## Customizing the conventions

The rules are deliberately opinionated — a consistent set beats a perfect one. To adopt your own:

1. Fork the repository.
2. Edit the source text in `plugins/unity-project-setup/skills/unity-project-setup/templates/` (`docs/` holds the rules themselves).
3. When changing layers, keep the layer table in `scripts/scaffold.ps1` and §2 of `templates/docs/architecture-design.md` in sync.
4. Bump `version` in `plugins/unity-project-setup/.claude-plugin/plugin.json`, `plugins/unity-project-setup/.codex-plugin/plugin.json` and the root `.claude-plugin/marketplace.json`.

## Repository layout

```
.claude-plugin/marketplace.json          Claude Code marketplace listing
.agents/plugins/marketplace.json         Codex marketplace listing
plugins/unity-project-setup/
  .claude-plugin/plugin.json             Claude Code plugin metadata and version
  .codex-plugin/plugin.json              Codex plugin metadata and version
  skills/unity-project-setup/
    SKILL.md                             workflow and judgment calls (what to ask, what to default)
    scripts/scaffold.ps1                 folders, asmdefs, template copies (skips existing files)
    templates/                           source of every file written into the project
    references/                          layer decisions, adoption path, why each rule exists
README.ko.md                             Korean summary
tests/scaffold.Tests.ps1                 scaffold checks, run by CI
tests/ship-sync.Tests.ps1                ship-to-develop git steps against throwaway repositories, run by CI
.github/workflows/scaffold.yml           CI: the checks on Ubuntu, macOS and Windows
```

## Verification status (0.4.2)

- **Automated (CI on every push to `main` and every pull request):** two scripts run on PowerShell 7 (Ubuntu, macOS, Windows) and Windows PowerShell 5.1.
  - [`tests/scaffold.Tests.ps1`](tests/scaffold.Tests.ps1), 175 checks: dry run and real run, then a re-run that skips everything, also with the `.meta` files Unity writes beside every script; folders, asmdefs and reference rules; layer removal, URP off and fast Play Mode; missing-package warnings, invalid input and a non-Unity folder; a trailing path separator; refusing a layer folder that already holds code, with nothing written, including when a same-named asmdef is already there; `-DocsOnly` (no code or folders, adoption notes, merge report, existing files unchanged); product name read from the project; LFS entries left out when binaries are already committed without LFS; stable branch detection (also with no commits yet, a single differently named branch, an unreadable repository); a project without Test Framework; reserved prefixes and a type named like the prefix; a file where a folder must go; a hand-written `.gitignore`; a stale `EditorInstance.json`; `-Adopted` for a project with its own scripts outside the layers; re-runs on a project that has grown (kept prefix and skipped layers, late test assembly, left out when its name is already in use); the project's own files under a starter file's name; a same-named assembly elsewhere; a path too long for Windows PowerShell 5.1; the repository's `.git/config` left untouched; an assembly name declared under another file name or in an embedded package; an `.asmref` that names a layer's assembly about to be created (refused; not one into a layer assembly that already exists, one that names the test assembly while Test Framework is missing, or one in a folder Unity does not import; the same two exceptions for an asmdef that declares a layer's assembly name); a project in a subfolder of the repository, checked with `git check-attr` (LFS, smart merge and line endings must actually apply); a later run on a project set up earlier whose layer folders hold only the starter code (reported as a re-run with the prefix in use; no Unity steps asked for unless the run wrote code; options that cannot change files that already exist called out; an Apply Defaults from an earlier version that still sets color space or orientation called out and left alone); scripts in an `.asmref` folder of a layer assembly that already exists, by name or by GUID, not counted as code outside the layers
  - [`tests/ship-sync.Tests.ps1`](tests/ship-sync.Tests.ps1), 22 checks: the `ship-to-develop` git steps against throwaway repositories with someone else's uncommitted work in the tree — a fresh clone without a local `develop`, a behind-only `develop` fast-forwarded without touching the tree, and both sides moved (fast-forward refused; with the user's OK, merging `origin/develop` keeps the earlier merge commit), the first ship of `develop`, and a switch to the task branch that git refuses because an uncommitted file differs between the two branches (nothing changes). It also confirms the 0.2.1 step (`git pull --rebase` before committing) is refused in that setup
- **Run by the author, not automated:** end-to-end in Unity 6000.3.28f1 (batch mode, fresh project with Input System 1.20.1, Test Framework 1.6.0, uGUI 2.0.0):
  - all generated code compiles; scripts placed in a layer folder compile into that layer's assembly (none fall into `Assembly-CSharp`)
  - **Tools > Project Setup > Apply Defaults** runs, and its settings are written to `ProjectSettings/` when Unity saves (here, on batch-mode quit; in the Editor, File > Save Project). Without `-FastPlayMode` the Enter Play Mode settings are left untouched; with it, Domain Reload is turned off
  - the 13 EditMode tests pass through the Unity Test Runner. The no-GC-allocation check on Publish was confirmed to fail when Publish allocates
  - with game-specific settings removed from Apply Defaults: on a fresh project without the Input System package, orientation, Active Input Handling and color space are identical before and after Apply Defaults (only the product/company name changes), and the 13 tests pass
  - forbidden references fail to compile: Core → UnityEngine (`CS0246`) and UI → Gameplay (`CS0234`)
  - re-run for 0.2.2 on a new project that also has URP 17.3.0: with a script in every layer, all eight assemblies build and their package references (TextMeshPro, uGUI, Input System, URP) resolve; Apply Defaults (then still setting orientation, input and color space, removed since) saved its settings; 13/13 tests pass; a bare `: Editor` inside the `<Prefix>.Editor` namespace fails with `CS0118` and `: UnityEditor.Editor` compiles
- **Git steps on the generated project (run by the author):**
  - `git init -b main`, first commit on `main`, then `develop` on the same commit
  - `git lfs install --local` leaves the global git config unchanged
  - `.gitignore` excludes `Library/`; images route through LFS
  - with the merge driver from `docs/collaboration.md` §2a configured, git invokes UnityYAMLMerge and combines edits to two different fields of a settings asset
  - the `ship-to-develop` git sequence with no remote: `feat/` commit → merge into `develop` → branch deleted, no push (the steps with a remote are automated, above)
- **Install:** installing as a Claude Code plugin from this repository, which registers one skill.
- **Live Editor, existing project (run by the author):** the installed plugin was used by an agent on an existing Unity 6.3 project with 23 scripts and uncommitted work in progress, in the open Editor:
  - Layer assemblies were added beside the existing code. That code stayed in `Assembly-CSharp` and still compiled.
  - Apply Defaults ran from the **Tools** menu.
  - 13/13 tests passed in the Test Runner.
  - The `CS0234` violation appeared in the Console (above).
  - Following `ship-to-develop`, the agent staged only the setup files, leaving the work in progress untouched. It committed on a `feat/` branch, merged into `develop`, and **stopped before pushing** to ask.

  ![Unity Test Runner: 13 EventBus tests passing](media/test-runner.jpg)
- **0.4.2, run on the author's machine by a coding agent** (Unity 6000.3.28f1 on Windows, Windows PowerShell 5.1):
  - Fresh project, batch mode: an `.asmref` that names `Game.Core` is refused before setup, with nothing written. Without Test Framework 25 files are written and compile; after installing the package a second run adds the two test files. Apply Defaults logs its four lines and leaves `ProjectSettings.asset`, `EditorSettings.asset` and `VersionControlSettings.asset` unchanged on a new project. 13/13 EditMode tests.
  - The Unity behaviour the `.asmref` and asmdef checks rely on, in batch mode and in an open Editor: an asmdef that declares a layer's assembly name under `Assets/Old~/` gives no duplicate-assembly error and gets no `.meta`; a class in a folder with an `.asmref` to `<Prefix>.Gameplay` ends up in that assembly's DLL.
  - With Input System 1.20.1, uGUI 2.0.0 and URP 17.3.0 installed, scripts in the Gameplay and UI layers that use those packages compile, and 13/13 pass.
  - A project set up with an earlier version, in an open Editor: the dry run reports a re-run with the prefix in use and warns that its Apply Defaults still sets color space, screen orientation and Active Input Handling; nothing is written. Its 13 EditMode tests pass.
  - The scaffold runs with spaces and non-ASCII characters in both the skill's path and the project's path.
  - `git init -b main` and `git lfs install --local` on the new project leave the global git config unchanged; staging takes the `.meta` files and nothing under `Library/`.
- **0.4.0, run on the author's machine by a coding agent** (Unity 6000.3.10f1, batch mode unless noted):
  - New project: 27 files written; the generated code compiles; Apply Defaults runs and its settings (a new product name, fast Play Mode) are on disk after the batch run quits; 13/13 EditMode tests; a second scaffold run after Unity wrote its `.meta` files skips all 27. 13/13 on Unity 6000.6.3f1 as well.
  - A project without Test Framework compiles (the test assembly is left out); after installing the package and running the scaffold again, the two test files are added and 13/13 pass.
  - `-Adopted` beside a script outside the layers, and another prefix with the three optional layers skipped and a non-ASCII product name: both compile and pass 13/13.
  - A type named like the prefix: `using <Prefix>.Core;` outside the layers fails with `CS0426`, which is why the scaffold warns.
  - Existing project (27 scripts in the layer folders under same-named asmdefs, 248 binaries committed without LFS, `master` + `develop`), fresh clone: the plain run is refused with nothing written; `-DocsOnly` writes 11 files, none under `Assets/`, no tracked file modified, `.git/config` untouched; Unity then compiles it with 0 errors and its own 19 EditMode tests pass. The same in a live Editor.
  - A clone of a scaffolded project: Unity recreates the empty folders from their `.meta` files and `git status` stays clean.
  - A second Unity (batch mode) on a project that is already open exits with code 1 and no reason in its log.
  - Agents with no prior context followed SKILL.md end to end on an existing project and on new ones, before and after it was rewritten.
- **Not yet verified:**
  - Unity on macOS or Linux (the PowerShell side runs there in CI; every Unity run above was on Windows)
  - a folder whose name starts with `.` (only the `~` case was run in Unity)
  - `-DocsOnly` on a real project has not been run again since 0.4.0
  - Unity 2022 LTS or older (everything above is Unity 6)
  - Unity compile and tests in CI (these run only on the author's machine today)
  - installing on agents other than Claude Code
  - moving an existing project's scripts into the layers (the adoption steps in `setup-decisions.md`)

## License

[MIT](LICENSE). The bundled `.gitignore` template is derived from [github/gitignore](https://github.com/github/gitignore) (CC0-1.0) and the `.gitattributes` template from [gitattributes/gitattributes](https://github.com/gitattributes/gitattributes) (MIT); their attribution headers are kept in the files.
