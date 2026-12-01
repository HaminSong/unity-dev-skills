---
name: unity-project-setup
description: Prepares a new Unity project for development with AI coding agents — layered assembly definitions the compiler enforces, a standard folder tree, Editor-applied project settings, Unity git files, and an AGENTS.md plus docs/ set that agents read first and keep current. A project that already has code gets only the docs and rule files, marked as adopted so they do not override what the code does. Use when the user has just created a Unity project and wants it set up, asks for a folder structure, asmdefs or architecture for a Unity game, or wants a Unity project made ready for AI agents. Not for general coding-style questions. Complements unity:new-unity-project, which creates the project.
---

# Unity Project Setup

Lays the groundwork and ground rules for handing a Unity project to AI agents.

Agents do good work when the repository tells them where code goes, what they must not touch, how to check their own work and how to hand off to the next session. They do poor work when those answers live only in someone's head. Teams usually learn the answers one incident at a time: a file grows to 2,000 lines, so a split rule appears; branch names drift three ways, so a naming rule appears; a test overwrites an open prefab, so a testing rule appears. By then the rules are scattered across chats and half-remembered docs. This skill writes the whole set into the project on day one: assemblies that the compiler enforces, settings applied through the Editor, and a `docs/` set that agents read first and keep current. The rules come from a mobile game in development, built by one developer with several AI agents; `references/why-these-rules.md` records the incident behind each one.

**What this skill produces:** folders, `.asmdef` files, starter C# code with tests, an Editor menu that applies project settings, git attributes and ignores, an `.editorconfig`, a `docs/` set, `AGENTS.md`/`CLAUDE.md`, and a project-local commit skill. A project that already has its own code gets the docs and rule files only. It ends with a report of what was created and what still needs checking inside Unity.

**What it does not do:** create the Unity project, install packages, move existing scripts, or touch `ProjectSettings/*.asset` files directly. Use `unity:new-unity-project` (or Unity Hub) first if the project does not exist yet.

## Workflow

Work through the steps in order. Steps 0, 2 and 3 are scripted; the judgment lives in steps 1 and 4.

### Step 0 — Look before asking: a plain dry run

Confirm `ProjectSettings/ProjectVersion.txt` exists at the target path. If it does not, this is not a Unity project yet: offer to create one with `unity:new-unity-project` or Unity Hub, then come back.

Then run the scaffold as a dry run with no other options. It writes nothing and tells you which path the project is on:

```powershell
# Windows (built-in PowerShell 5.1)
powershell -ExecutionPolicy Bypass -File "<skill dir>/scripts/scaffold.ps1" -ProjectPath "<project>" -DryRun
# macOS / Linux (PowerShell 7): same arguments
pwsh -File "<skill dir>/scripts/scaffold.ps1" -ProjectPath "<project>" -DryRun
```

`-ExecutionPolicy Bypass` applies only to this one process; it lets the unsigned script run without changing the machine's policy. If neither `powershell` nor `pwsh` exists, tell the user PowerShell 7 is needed and stop rather than recreating the script's work by hand.

Read the path off the output:

| The dry run says | The project is | Path |
|---|---|---|
| `Mode : full scaffold` | New, or its scripts live outside the layer folders | **New-project path.** If the `Scripts` line counts scripts that are the project's own code (it leaves out third-party and sample folders, and folders an `.asmref` puts into a layer assembly; look at the folders it names), add `-Adopted`: the layers and starter code are still written, but the rule docs arrive marked as *adopted* and the naming rules stay out of `.editorconfig`. Existing scripts are not moved; they stay in `Assembly-CSharp`. |
| `ERROR  Layer folder(s) already contain code …` | An existing project with code in `Assets/Scripts/Core`, `Gameplay`, `UI` … | **Existing-project path:** `-DocsOnly`. Here the `ERROR` is the expected answer, not a failure. It holds even when the folders and asmdef names already match the layout (`Game.Core.asmdef` and so on): starter code dropped next to real code duplicates what is there. The refusal prints nothing else, so run the dry run once more with `-DocsOnly` to get the facts below. (A project set up with `-DocsOnly` before answers the same way; `-DocsOnly` then only adds what is missing.) Read "Adopting in an existing project" in `references/setup-decisions.md` before going on. |
| `Mode : re-run on a project this skill set up earlier …` | Set up by this skill before | **Re-run.** Existing files are never changed, so only what is missing gets written; the text in brackets says how much. On a project that has grown since, that is docs and rule files only. While the layer folders still hold nothing but the starter code, missing asmdefs and starter code are written too (for example the test assembly, once Test Framework is installed). Skip Step 1: do not ask for the prefix or pass `-Prefix` (the `Prefix` line shows the one in use), and options that go into files that already exist (`-Product`, `-Company`, `-FastPlayMode`, `-Adopted`) no longer apply. Do Step 3 only if the `Next` line asks for it, which it does when the run wrote code. |

The same output carries three more facts. Use them; do not ask the user for them:

- **`Editor` line — is this project open in Unity right now?** (The script reads `Library/EditorInstance.json`, which Unity keeps while a process has the project open, and checks that the process is alive.)
  - **`OPEN`:** work through that Editor (a bridge such as Unity MCP or `unity-cli`, or ask the user). Never launch a second Editor or a batch-mode run on the same project: Unity refuses a second instance, and in batch mode it exits with code 1 without logging why, which reads like a broken project. New files trigger a recompile when the Editor regains focus. If it is in Play Mode, wait until it stops — never edit scripts during Play.
  - **Not running:** batch mode is fine (Step 3). Ask before opening an Editor window on the user's screen.
- **`Git` line — the repository, the stable branch and Git LFS.** It starts with `no repository here`, the current branch, or `HEAD detached`. `main`, `master` or origin's default branch is read from the repository and used in the docs (`-StableBranch` overrides; with no repository the docs say `main`). If the repository already has binaries committed without LFS, the LFS entries are left out of `.gitattributes` and a `WARN` gives the count: adding them would make every one of those files show as modified. `-Lfs on` adds them anyway — only when the user wants an LFS migration.
- **`WARN` lines** are things to tell the user. They are explained where they apply below.

On the new-project path only: scripts that have no asmdef of their own — the project's existing scripts, Asset Store packages, `Plugins/` — compile into `Assembly-CSharp` or `Assembly-CSharp-firstpass`, which layer assemblies cannot reference. Tell the user: code in the layers can use them only after they get an asmdef.

### Step 1 — Ask once, with defaults

Ask only these, in a single round (use a multiple-choice question tool such as `AskUserQuestion` if available). If the user says "just use defaults", use the defaults without asking again. Read out what Step 0 detected (stable branch, LFS, the product name) alongside the questions.

The skill makes no game-specific choices. Target platform, screen orientation, input handling (Input System, legacy Input or a plugin), color space and UI framework stay exactly as the project has them. Do not ask about them, and do not change them.

**New-project path.** Tell the user in two lines what they are agreeing to: the full folder tree and one asmdef per layer are always created, even if empty; `.gitattributes` routes binaries through Git LFS (unless Step 0 left it out).

| Setting | Default | Why it matters |
|---|---|---|
| Assembly / namespace prefix | `Game` | Becomes every asmdef name (`Game.Core`) and root namespace. Tedious to change later. PascalCase. Names .NET or Unity already use as a namespace (`System`, `Unity`, `UnityEngine`, `UnityEditor`, `Editor` …) are refused. If the project already has a type with that exact name (a `Game` class is common), the scaffold warns: pick another prefix, because scripts outside the layers could then no longer write `using Game.Core;`. |
| Product and company name | Keep the project's current names | Pass `-Product` / `-Company` only if the user gives new names. Renaming moves `persistentDataPath` and PlayerPrefs, so existing save data would look lost. The docs are titled with the product name: if it is clearly not the game's name (`My project`, `New Unity Project`, a folder or test name), say so and ask what the docs should call the game — that title is fixed by hand in Step 4 and does not touch Player Settings. |
| Layers to leave out | None | Only `Data`, `UI` and `Persistence` are optional. See `references/setup-decisions.md` before dropping any — when unsure, keep them. |
| Fast Enter Play Mode | Off (Unity default) | Opt-in with `-FastPlayMode`: Play starts almost instantly because Domain Reload is skipped, but static fields keep values between Play sessions. Offer it; never turn it on without a yes. |
| One line describing the game | Left empty | Goes into the docs index in Step 4. Optional. |
| Unity smart-merge driver | Not configured | `.gitattributes` marks scenes and prefabs for Unity's merge tool, but git uses it only once the driver is configured in this repository (Step 5). Offer it. |

With `-Adopted`, add two things from the existing-project table below: the language of the new docs, and the naming rules (left out unless the existing fields already use `_camelCase`).

**Existing-project path.** Tell the user what they are agreeing to: only docs and rule files are written; nothing under `Assets/` changes; the new rules arrive marked as *adopted*, meaning the existing code wins wherever the two differ. Layers, fast Play Mode and product names do not apply. Look at the code and the repository before asking, so the questions carry your findings:

| Setting | Default | Why it matters |
|---|---|---|
| Composition root | The class you found, if there is one | The class that creates and wires the project's services. Name what you found and let the user confirm; pass it as `-CompositionRoot`, and the docs name it instead of `GameBootstrapper`. |
| Naming rules in `.editorconfig` | Off | Read a few existing files first. Offer `-NamingRules on` only when private fields already use `_camelCase`; otherwise every existing field becomes a warning and agents start mixing two styles. |
| Branch flow | Keep the project's | The docs and the commit skill describe `feat/` branches merged into `develop`. Look at `git branch -a` and recent commit titles. If the repository works another way (no `feat/` branches, another title convention, other long-lived branches, or the `WARN` about a missing `develop`), say what you saw and ask which flow the rules should describe. |
| Language of the new docs | The language the project's own docs are written in | The templates are English. If the project's docs are in another language, translate the new ones in Step 4 unless the user prefers English. |
| Adding to the project's own rule files | Yes: one short section in `AGENTS.md`, missing lines in `.gitignore` | Existing files are never rewritten, only added to. If the project's rules restrict who may edit them (shared files, lead-only), say so and ask; on a no, the exact lines go into the report for whoever owns the file. |
| One line describing the game | Taken from the project's own docs if they have one, else left empty | Goes into the docs index in Step 4. |
| Unity smart-merge driver | Not configured | As on the new-project path. |

The prefix is not asked here: with `-DocsOnly` the scaffold takes it from `Assets/Scripts/Core/<Prefix>.Core.asmdef` when there is one (the `Prefix` line shows where it came from). It is only used in the docs' wording.

### Step 2 — Scaffold with `scripts/scaffold.ps1`

The script does everything that must come out the same every time: folders, asmdefs with correct references, template copies and placeholder substitution. Run the dry run again with the options from Step 1, show the user what will be written, then run it for real. No second confirmation is needed unless the dry run shows something their answers did not cover.

```powershell
# new project (add -Adopted when the project has its own scripts elsewhere; -Product / -Company only for new names)
powershell -ExecutionPolicy Bypass -File "<skill dir>/scripts/scaffold.ps1" -ProjectPath "<project>" -Prefix Game -DryRun
# existing project (drop -CompositionRoot if there is none)
powershell -ExecutionPolicy Bypass -File "<skill dir>/scripts/scaffold.ps1" -ProjectPath "<project>" -DocsOnly -CompositionRoot <ClassName> -DryRun
```

Run it unpiped: cutting the output short (`| Select-Object -First …`) stops the script partway. If that happens, run it again; it finishes what is missing.

Options:

- `-DocsOnly` writes `docs/`, `AGENTS.md`, `CLAUDE.md`, `.editorconfig`, the git files and the commit skill, and nothing else: no folders, no asmdefs, no starter code. The generated `coding-guidelines.md` and `architecture-design.md` open with an **Adopted** note that tells agents the existing code wins.
- `-Adopted` is the full scaffold for a project that already has its own scripts outside the layer folders: same files, with the rule docs marked as adopted and no naming rules.
- `-CompositionRoot`, `-NamingRules on|off`, `-StableBranch <name>`, `-Lfs on|off`: see Steps 0 and 1.
- `-Skip "Persistence,UI"` drops optional layers. They are removed from other asmdefs' references and from the tables and diagram in the generated docs. Prose mentions are not rewritten — fix those in Step 4.
- `-FastPlayMode` makes Apply Defaults turn Domain Reload off. Pass it only if the user said yes in Step 1.
- `-Urp false` omits URP references even when URP is installed (default: auto-detect from the package manifest).

Reading the output:

- `WRITE` / `DIR` are created. `SKIP` means the file exists and was left untouched — existing files are never changed. `.meta` files are never written; Unity generates them.
- `MERGE` under a `SKIP` means the existing file leaves the setup incomplete (an `AGENTS.md` that never mentions the new docs, a `.gitignore` that does not ignore `Library/`). The summary repeats them under "Merge by hand". Do that in Step 4; never leave them without telling the user.
- `SKIP … (exists: the project's own document …)` means a file under `docs/` already has that name but is not the template's. Read it, and make sure `AGENTS.md` and the docs index describe it for what it is.
- A refusal starts with `ERROR`, exits with code 1 and writes nothing. Outside Step 0, read it out and act on it rather than retrying with different flags.
- `WARN  No effect …`: an option was passed that goes into a file that already exists (`-Product`, `-Company` and `-FastPlayMode` into `ApplyProjectSettings.cs`, `-Adopted` into the rule docs). Nothing was changed. If the user wants the change, edit that file by hand as the line says.
- `WARN` about **an Apply Defaults written by an earlier version of this skill**: the project's `ApplyProjectSettings.cs` still sets the settings the line names (color space, screen orientation, Active Input Handling) each time the menu runs, and would put them back over whatever the project has chosen since. Tell the user before Step 3. Run Apply Defaults only after they confirm those values, or after you removed those lines from the file with their OK.
- `WARN` about **Test Framework**: without the package the test assembly and `EventBusTests` are **not written**, because one assembly that does not compile blocks Play Mode and every Editor menu. Everything else is written and compiles. Offer to install the package (via `unity:unity-package-management` if available) rather than editing `manifest.json` by hand, then run the scaffold again — it adds just the missing test files. Optional packages (Input System, uGUI/TextMeshPro, URP) are referenced only when installed.

What the script lays down on the new-project path:

| Location | Contents |
|---|---|
| `Assets/` | `Art`, `Audio`, `Data`, `Materials`, `Prefabs`, `Scenes`, `Settings`, `Shaders`, `ThirdParty` (no `Resources/` — Unity discourages it; use direct references or Addressables) |
| `Assets/Scripts/<Layer>/` | One asmdef per layer; reference rules in `templates/docs/architecture-design.md` §2 |
| `Assets/Scripts/Core/` | `IEventBus`, `EventBus`, `IGameEvent` + `GameBootedEvent` |
| `Assets/Scripts/Core/Tests/EditMode/` | Test asmdef and `EventBusTests` (13 tests) |
| `Assets/Scripts/Bootstrap/` | `GameBootstrapper` composition root skeleton (not attached to any scene) |
| `Assets/Scripts/Editor/ProjectSetup/` | `ApplyProjectSettings` (run in Step 3) |
| Project root | `.gitattributes`, `.gitignore`, `.editorconfig`, `AGENTS.md`, `CLAUDE.md` |
| `docs/` | `README.md` (index), `ARCHITECTURE_MAP.md`, `architecture-design.md`, `coding-guidelines.md`, `collaboration.md`, `workflow.md` (idea → proposal → decision → plan → change, where documents go), `tasks/TEMPLATE.md` |
| `.claude/skills/ship-to-develop/` | Project skill: commit → sync `develop` → merge into `develop` → push only with a separate OK |

### Step 3 — Compile, apply settings and test inside Unity

**Existing-project path and re-runs: skip this step.** No code or menu was added, so there is nothing new to compile or run.

Settings are applied through the Editor API rather than by copying `ProjectSettings/*.asset`. Those files change format between Unity versions; copying them from another project corrupts settings or is silently ignored.

**Editor open on the project** (the `Editor` line said `OPEN`) — through the Editor, yourself if you drive it, otherwise ask the user:

1. Let Unity compile the new files: focus the Editor, or press Ctrl+R / Cmd+R to refresh. Check the Console has zero errors; the new **Tools** menu appearing is a quick sign the Editor assembly compiled. Each layer that has no script yet logs a warning ("will not be compiled, because it has no scripts associated with it") until it gets its first one; that is expected.
2. Run **Tools > Project Setup > Apply Defaults**. It is idempotent and sets only what the workflow needs:
   - Asset Serialization: Force Text; Version Control: Visible Meta Files (git diffs and merges depend on them)
   - Product and company name, only if new ones were given at scaffold time
   - Only with `-FastPlayMode`: Enter Play Mode Options on, Domain Reload off, Scene Reload on. Without it, Enter Play Mode settings are left untouched. The coding rule "reset mutable statics on Play" in `coding-guidelines.md` applies either way, so the project can switch later without new bugs.
   It never changes orientation, input handling, color space or target platform.
3. **File > Save Project.** Settings are written to `ProjectSettings/` only when Unity saves; until then they live in memory.
4. Run the `<Prefix>.Core.Tests` EditMode tests and confirm all 13 pass (if Test Framework was missing, install it and re-run the scaffold first). Close any open Prefab Mode stage first — a test run can write a stale copy over an open prefab.

**Editor not running** — batch mode does the same four things without a window. Use the Editor version named in `ProjectSettings/ProjectVersion.txt` (Unity Hub installs it at `C:\Program Files\Unity\Hub\Editor\<version>\Editor\Unity.exe`, or `/Applications/Unity/Hub/Editor/<version>/Unity.app/Contents/MacOS/Unity`):

```powershell
# 1-3: compile, Apply Defaults, and save (a batch run writes ProjectSettings when it quits)
Unity -batchmode -quit -projectPath "<project>" -executeMethod <Prefix>.Editor.ProjectSetup.ApplyProjectSettings.ApplyDefaults -logFile "<apply log>"
# 4: tests (no -quit here: -runTests exits by itself)
Unity -batchmode -projectPath "<project>" -runTests -testPlatform EditMode -testResults "<results.xml>" -logFile "<test log>"
```

- Wait for the Unity process itself to exit (in PowerShell: `$p = Start-Process … -PassThru; $p.WaitForExit()` — `Start-Process -Wait` can hang on helper processes Unity leaves behind). The first import of a new project takes a few minutes.
- Success is: exit code 0; no `error CS` line in the log (other lines containing "error", such as licensing noise, do not count); four `[ProjectSetup]` lines from Apply Defaults; `result="Passed"` with `total="13"` in the results file.
- Use a separate log file for each run and keep log and result files outside the project.

The render pipeline is detected, not asked: if URP is installed, Gameplay, UI and Editor reference the URP runtime assemblies. HDRP or a custom pipeline gets no pipeline references; add them to the layers that need them.

If you cannot reach Unity either way, list these four items under "Still to do" in the report instead of claiming them, and do not make the first commit yet: the `.meta` files Unity generates for every new file and folder are part of that commit.

### Step 4 — Fill in what only this project knows

Templates arrive with placeholders filled but project facts empty. Leave a section empty rather than invent content. Step 5 commits what this step writes, so do it first.

**New-project path** (with `-Adopted`, do this list and the next one):

- `docs/README.md` — the one line describing the game, if the user gave one.
- The game's name in the titles of `docs/README.md` and `docs/ARCHITECTURE_MAP.md`, if the product name was a placeholder and the user gave a better one.
- `docs/ARCHITECTURE_MAP.md` — arrives listing the starter code. Change it only if layers were skipped or you added something. With `-Adopted`, add a row for the existing code (where it lives, that it compiles into `Assembly-CSharp`).
- `docs/architecture-design.md` §4 "Growth triggers" — one or two triggers this game is likely to hit, if the user named any.
- Any prose that still mentions a layer removed with `-Skip`.

**Existing-project path, and any run with `-Adopted` — the docs must describe this project, not the template.** Do not change code to make a rule true: that is a proposal for the user (`docs/workflow.md`), not part of setup.

- **Merge every file listed under "Merge by hand"**, as agreed in Step 1. In the existing `AGENTS.md`, add one short section in the language the file uses: where the new documents are, that the project's existing rules win where they differ, and the commit rule. Add the missing `.gitignore` lines. Do not rewrite the project's existing rules. If the project restricts who may edit these files and the user did not say yes, leave them and put the exact lines to add in the report.
- **Index the project's own documents.** The new `docs/README.md` knows only the files this setup wrote; add the documents the project already had, and the one line describing the game.
- **Where a new rule contradicts an existing rule or the way the repository is actually run, the existing one stays.** Typical cases: where decisions are recorded, who may edit shared files, the branch flow, the commit-title convention. Change the new document to say what the project does. For the branch flow, rewrite every place that states it to the flow the user chose in Step 1: `docs/collaboration.md` §1–§3, the branch step in `docs/workflow.md`, the branch line in `docs/tasks/TEMPLATE.md`, and the body of `.claude/skills/ship-to-develop/SKILL.md` (keep its folder name; change its `description` if the flow no longer merges into `develop`). Whatever the repository cannot tell you — who makes which commits, what a branch is for — mark "not confirmed" with what you observed and list it under "Still to do", rather than stating a guess as the rule.
- **Fill the Adopted table at the top of `docs/coding-guidelines.md`.** For each row read enough code to say what the project does, and write it into the row: `followed`, `partly: <where not>`, `not followed: <what the code does instead>`, or `does not apply yet`. Add a row for any other rule in that document the code does differently. Keep the table — it is the record. Files over 400 lines go under `architecture-design.md` §5 with "predates these rules" as the reason; the clean-up condition is the user's to set.
- **Correct statements that are false for this project** in `architecture-design.md` (the layer table, the diagram, the principles) and in `coding-guidelines.md`: fix tables and diagrams outright, and for a rule the code does not follow keep the rule's sentence and add "In this project: …" after it. What you have not checked stays under the Adopted note. Record only what you saw: a suspected problem you could not verify (for example, whether something compiles) goes in the report as unverified, not into the docs as fact.
- `docs/ARCHITECTURE_MAP.md` — on the existing-project path, if it was written from the template, fill the table and draw the reference graph from the asmdefs. If the project already had one, leave it.
- Translate the new documents if Step 1 settled on another language: everything under `docs/` and the body of the `ship-to-develop` skill. Keep the first line of each document (an HTML comment that says the file came from this skill — a later run uses it to recognise the file), and keep `CLAUDE.md` and the skill's `name` as they are.

### Step 5 — Git

- **No repository yet:** `git init -b main`. Then Git LFS (next bullet). Stage everything `.gitignore` lets through — `Assets/`, `Packages/`, `ProjectSettings/`, the docs and rule files, `.claude/skills/`. With `-Adopted` that includes the project's existing files; tell the user they go into this commit. Commit only after the user confirms, **on `main`**: `chore: initial project setup (folders, assemblies, settings, docs, rules)`, with a body that says how it was verified. Then create and switch to `develop` (`git switch -c develop`), so both branches exist and point at the setup commit. This first commit is the one exception to the rules the setup just wrote in `docs/collaboration.md` (no task branch, `Packages/` included): there is nothing to branch from yet.
- Empty folders are carried by their `.meta` files: git tracks `Assets/Art.meta` and not the empty `Assets/Art`, and Unity recreates the folder from the `.meta` when a fresh clone is opened. Nothing to fix.
- **Git LFS:** if the scaffold left the LFS entries out (the `WARN` in Step 0), skip this bullet and tell the user why; do not add them back unless they ask for a migration. Otherwise check `git lfs version`. If it is installed, run `git lfs install --local` inside the repository — the plain `git lfs install` edits the user's global git config, which this skill must not touch. If it is not installed, tell the user before committing: the generated `.gitattributes` routes binaries through LFS, so either they install Git LFS first, or you remove the `lfs` lines from `.gitattributes`. Otherwise binaries are committed as plain files and later show as modified.
- **Existing repository:** do not switch branches or create `develop` on your own; if the `Git` line said `HEAD detached`, say so in the report and ask which branch the commit belongs on. Stage only the files this setup created or merged into (and their `.meta` files), including `.claude/skills/ship-to-develop/` — never `git add -A`, the tree may hold other people's work — and commit only after the user confirms.
- If the user said yes to the Unity smart-merge driver in Step 1, configure it for this repository (`git config`, never `--global`), using the installed Editor's `UnityYAMLMerge` path. The exact commands are in the generated `docs/collaboration.md` §2a. Without it, `merge=unityyamlmerge` in `.gitattributes` silently falls back to a plain text merge; if it was not configured, list it under "Still to do".
- Add a remote or push only when the user gives you the remote.

### Step 6 — Report

Keep it short, in this order. Leave out lines that do not apply to the path taken.

1. **Created** — files written (asmdef list and starter code on the new-project path; docs and rule files on both); existing files that were skipped, and which of them you merged by hand.
2. **Chosen and detected values** — prefix, product/company, removed layers, fast Play Mode (new project); composition root, naming rules, branch flow, language (existing project). Mark which were defaults. Detected: stable branch, whether LFS entries were left out.
3. **What the code follows and does not** (existing project or `-Adopted`) — from the Adopted table, in a few lines.
4. **Verified in Unity** vs. **not verified** — compile, Apply Defaults, saved settings, tests. Never mark something verified because the code looks right.
5. **Git** — committed or not, current branch (or detached `HEAD`).
6. **Still to do** — whatever the user has to do or decide: attach `GameBootstrapper` to an object in the first scene, the game's one-line description, the smart-merge driver, an undecided branch flow, anything Step 3 could not reach.

## Reference files

Read these only when the situation calls for them.

- `references/setup-decisions.md` — whether to drop or add layers; differences for 2D, target platforms, multiplayer and throwaway prototypes; the path for adopting this structure in an existing project (read it on the existing-project path).
- `references/why-these-rules.md` — the incident behind each rule. Read it when the user asks "why does this rule exist?" or wants to change one, so they change it knowing what it prevents.
- `templates/` — the source text of every file the scaffold writes. `templates/docs/` is the single source of truth for the rules themselves; this file deliberately does not restate them.

## Adapting the conventions

The rules are opinionated on purpose: a consistent set is worth more than a perfect one. Teams that want different conventions should fork and edit `templates/` — for example, replace the `develop`-based flow in `templates/docs/collaboration.md` and the `ship-to-develop` skill with trunk-based development, or relax the file-size limits in `coding-guidelines.md`. Keep `scaffold.ps1`'s layer table and `architecture-design.md` §2 in sync when changing layers.
