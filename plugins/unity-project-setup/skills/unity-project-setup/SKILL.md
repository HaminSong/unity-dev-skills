---
name: unity-project-setup
description: Prepares a new Unity project for development with AI coding agents — layered assembly definitions the compiler enforces, a standard folder tree, Editor-applied project settings, Unity git files, and an AGENTS.md plus docs/ set that agents read first and keep current. A project that already has code gets only the docs and rule files, marked as adopted so they do not override what the code does. Use when the user has just created a Unity project and wants it set up, asks for a folder structure, asmdefs or architecture for a Unity game, or wants a Unity project made ready for AI agents. Not for general coding-style questions. Complements unity:new-unity-project, which creates the project.
---

# Unity Project Setup

Lays the groundwork and ground rules for handing a Unity project to AI agents.

Agents do good work when the repository tells them where code goes, what they must not touch, how to check their own work and how to hand off to the next session. They do poor work when those answers live only in someone's head. Teams usually learn the answers one incident at a time: a file grows to 2,000 lines, so a split rule appears; branch names drift three ways, so a naming rule appears; a test overwrites an open prefab, so a testing rule appears. By then the rules are scattered across chats and half-remembered docs. This skill writes the whole set into the project on day one: assemblies that the compiler enforces, settings applied through the Editor, and a `docs/` set that agents read first and keep current. The rules come from a mobile game in development, built by one developer with several AI agents; `references/why-these-rules.md` records the incident behind each one.

**What this skill produces:** folders, `.asmdef` files, starter C# code with tests, an Editor menu that applies project settings, git attributes and ignores, an `.editorconfig`, a `docs/` set, `AGENTS.md`/`CLAUDE.md`, and a project-local commit skill. It ends with a report of what was created and what still needs checking inside Unity.

**What it does not do:** create the Unity project, install packages, or touch `ProjectSettings/*.asset` files directly. Use `unity:new-unity-project` (or Unity Hub) first if the project does not exist yet.

## Workflow

Work through the steps in order. Steps 2 and 3 are deterministic and scripted; the judgment lives in steps 0, 1 and 5.

### Step 0 — Preflight

- Confirm `ProjectSettings/ProjectVersion.txt` exists at the target path. If it does not, this is not a Unity project yet: offer to create one with `unity:new-unity-project` or Unity Hub, then come back.
- **Decide the path** from the layer folders (`Assets/Scripts/Core`, `Data`, `Gameplay`, `UI`, `Persistence`, `Bootstrap`, `Editor`):
  - **None holds code** (a new project, or one whose scripts live elsewhere): the full scaffold is safe. New asmdefs only capture their own new folders. Existing scripts stay in `Assembly-CSharp`, and keep compiling there, because the layer assemblies are auto-referenced. Tell the user that existing code is not moved.
  - **Any holds code this skill did not write:** take the **existing-project path** — `-DocsOnly` in Step 2. This is true even when the folders and asmdef names already match the layout (`Game.Core.asmdef` and so on): matching names do not make the project a re-run, and starter code dropped next to real code duplicates what is there (a second composition root, an unused event bus). The scaffold checks this itself: without `-DocsOnly` it lists the folders, writes nothing and stops. A project this skill set up earlier and that has grown since is an existing project too.
- **Existing files are never changed**, which can leave the setup incomplete: an `AGENTS.md` that never mentions the new docs, a `.gitignore` without the new lines. The scaffold prints a `MERGE` line for each such file, saying what is missing. Merge them by hand in Step 5; never leave them as they are without telling the user.
- If the project contains code without its own asmdef outside `Assets/Scripts` (Asset Store packages, `Plugins/`), warn that layer assemblies cannot reference `Assembly-CSharp` or `Assembly-CSharp-firstpass`. Code that needs those assets will only compile after they get an asmdef.
- **Find out whether the Unity Editor has this project open before doing anything with Unity.** The scaffold's dry run prints an `Editor` line (it reads `Library/EditorInstance.json`, which exists only while an Editor has the project open, and checks that the process is alive).
  - **`OPEN`:** work through that Editor (a bridge such as Unity MCP or `unity-cli`, or ask the user). Never launch a second Editor or a batch-mode run on the same project: Unity refuses, exits with code 1 and logs no reason, and a second window only shows the user an error dialog. New files trigger a recompile when the Editor regains focus. If it is in Play Mode, wait until it stops — never edit scripts during Play.
  - **Not running:** opening the project or using batch mode is fine. Ask before opening a window on the user's screen.

### Step 1 — Ask once, with defaults

Ask only these, in a single round (use a multiple-choice question tool such as `AskUserQuestion` if available). If the user says "just use defaults", use the defaults without asking again.

Along with the questions, tell the user in two lines what they are agreeing to:
- The full folder tree and one asmdef per layer are always created, even if empty.
- `.gitattributes` routes binaries through Git LFS.

The skill makes no game-specific choices. Target platform, screen orientation, input handling (Input System, legacy Input or a plugin), color space and UI framework stay exactly as the project has them. Do not ask about them, and do not change them.

| Setting | Default | Why it matters |
|---|---|---|
| Assembly / namespace prefix | `Game` | Becomes every asmdef name (`Game.Core`) and root namespace. Tedious to change later. PascalCase. Names .NET or Unity already use as a namespace (`System`, `Unity`, `UnityEngine`, `UnityEditor`, `Editor` …) are refused. If the project already has a type with that exact name (a `Game` class is common), the scaffold warns: pick another prefix, because scripts outside the layers could then no longer write `using Game.Core;`. |
| Product and company name | Keep the project's current names | Pass `-Product` / `-Company` only if the user gives new names. Renaming moves `persistentDataPath` and PlayerPrefs, so existing save data would look lost. |
| Layers to leave out | None | Only `Data`, `UI` and `Persistence` are optional. See `references/setup-decisions.md` before dropping any — when unsure, keep them. |
| Fast Enter Play Mode | Off (Unity default) | Opt-in with `-FastPlayMode`: Play starts almost instantly because Domain Reload is skipped, but static fields keep values between Play sessions. Offer it; never turn it on without a yes. |

**Existing-project path: ask these instead.** Layers, fast Play Mode and product names do not apply, because nothing is scaffolded and no settings menu is added. Tell the user what they are agreeing to: only docs and rule files are written; nothing under `Assets/` changes; the new rules arrive marked as *adopted*, meaning the existing code wins wherever the two differ.

| Setting | Default | Why it matters |
|---|---|---|
| Assembly / namespace prefix | The prefix the project's asmdefs already use, else `Game` | Only used in the docs' wording here. |
| Composition root | None | The class that creates and wires the project's services, if it has one. Find it in the code and confirm; pass it as `-CompositionRoot`, and the docs name it instead of `GameBootstrapper`. |
| Naming rules in `.editorconfig` | Off | Read a few existing files first. Offer `-NamingRules on` only when private fields already use `_camelCase`; otherwise every existing field becomes a warning and agents start mixing two styles. |
| Language of the new docs | As generated (English) | If the project's own docs are in another language, ask whether to translate the new ones in Step 5. |

Two things are detected rather than asked, on both paths; the dry run's `Git` line shows them, so read it out:
- **Stable branch:** `main` or `master` (or origin's default branch) is read from the repository and used in the docs. Override with `-StableBranch`.
- **Git LFS:** if the repository already has binaries committed without LFS, the LFS entries are left out of `.gitattributes` and a `WARN` gives the count. Adding them would make every one of those files show as modified. `-Lfs on` adds them anyway — only when the user wants an LFS migration.

### Step 2 — Scaffold with `scripts/scaffold.ps1`

The script does everything that must come out the same every time: folders, asmdefs with correct references, template copies and placeholder substitution. Always run a dry run first and show the user what will be written, then run it for real.

```powershell
# Windows (built-in PowerShell 5.1)
powershell -ExecutionPolicy Bypass -File "<skill dir>/scripts/scaffold.ps1" `
  -ProjectPath "<project>" -Prefix Game -DryRun   # add -Product / -Company only for new names
# macOS / Linux (PowerShell 7): same arguments
pwsh -File "<skill dir>/scripts/scaffold.ps1" -ProjectPath "<project>" -Prefix Game -DryRun
```

`-ExecutionPolicy Bypass` applies only to this one process; it lets the unsigned script run without changing the machine's policy. If neither `powershell` nor `pwsh` exists, tell the user PowerShell 7 is needed and stop rather than recreating the script's work by hand.

Existing-project path — same script, docs and rule files only:

```powershell
powershell -ExecutionPolicy Bypass -File "<skill dir>/scripts/scaffold.ps1" `
  -ProjectPath "<project>" -DocsOnly -CompositionRoot <ClassName> -DryRun   # drop -CompositionRoot if there is none
```

Options:

- `-DocsOnly` writes `docs/`, `AGENTS.md`, `CLAUDE.md`, `.editorconfig`, the git files and the commit skill, and nothing else: no folders, no asmdefs, no starter code. The generated `coding-guidelines.md` and `architecture-design.md` open with an **Adopted** note that tells agents the existing code wins.
- `-CompositionRoot`, `-NamingRules on|off`, `-StableBranch <name>`, `-Lfs on|off`: see Step 1.
- `-Skip "Persistence,UI"` drops optional layers. They are removed from other asmdefs' references and from the tables and diagram in the generated docs. Prose mentions are not rewritten — fix those in Step 5.
- `-FastPlayMode` makes Apply Defaults turn Domain Reload off. Pass it only if the user said yes in Step 1.
- `-Urp false` omits URP references even when URP is installed (default: auto-detect from `Packages/manifest.json`).
- Existing files are reported as `SKIP` and left untouched. A `MERGE` line under a `SKIP` means the existing file leaves the setup incomplete; the summary repeats them under "Merge by hand". `.meta` files are never written — Unity generates them.
- A refusal is one `ERROR` line and exit code 1, with nothing written: read it out and act on it rather than retrying with different flags.
- `WARN` lines are things to tell the user. Test Framework matters most: without it the test assembly and `EventBusTests` are **not written**, because one assembly that does not compile blocks Play Mode and every Editor menu. Everything else is written and compiles. Offer to install the package (via `unity:unity-package-management` if available) rather than editing `manifest.json` by hand, then run the scaffold again — it adds just the missing test files. Optional packages (Input System, uGUI/TextMeshPro, URP) are referenced only when installed.
- `SKIP … (exists: the project's own document …)` means a file under `docs/` already has that name but is not the template's. Read it, and make sure `AGENTS.md` and the docs index describe it for what it is.

What the script lays down:

| Location | Contents |
|---|---|
| `Assets/` | `Art`, `Audio`, `Data`, `Materials`, `Prefabs`, `Scenes`, `Settings`, `Shaders`, `ThirdParty` (no `Resources/` — Unity discourages it; use direct references or Addressables) |
| `Assets/Scripts/<Layer>/` | One asmdef per layer; reference rules in `templates/docs/architecture-design.md` §2 |
| `Assets/Scripts/Core/` | `IEventBus`, `EventBus`, `IGameEvent` + `GameBootedEvent` |
| `Assets/Scripts/Core/Tests/EditMode/` | Test asmdef and `EventBusTests` (13 tests) |
| `Assets/Scripts/Bootstrap/` | `GameBootstrapper` composition root skeleton |
| `Assets/Scripts/Editor/ProjectSetup/` | `ApplyProjectSettings` (run in Step 3) |
| Project root | `.gitattributes`, `.gitignore`, `.editorconfig`, `AGENTS.md`, `CLAUDE.md` |
| `docs/` | `README.md` (index), `ARCHITECTURE_MAP.md`, `architecture-design.md`, `coding-guidelines.md`, `collaboration.md`, `workflow.md` (idea → proposal → decision → plan → change, where documents go), `tasks/TEMPLATE.md` |
| `.claude/skills/ship-to-develop/` | Project skill: commit → sync `develop` → merge into `develop` → push only with a separate OK |

### Step 3 — Apply project settings inside Unity

**Existing-project path: skip this step.** No code or menu was added, so there is nothing to compile or run; go to Step 4.

Settings are applied through the Editor API rather than by copying `ProjectSettings/*.asset`. Those files change format between Unity versions; copying them from another project corrupts settings or is silently ignored.

1. Let Unity compile the new files: focus the Editor, or press Ctrl+R / Cmd+R to refresh. If the Editor is not running (the `Editor` line from Step 2), batch mode can do steps 1–4 instead; if it is open, never start a second instance. Check the Console has zero errors; the new **Tools** menu appearing is a quick sign the Editor assembly compiled. The `unity` CLI can also recompile a running Editor, but only once the project has the Unity Pipeline package.
2. Run **Tools > Project Setup > Apply Defaults**. It is idempotent and sets only what the workflow needs:
   - Asset Serialization: Force Text; Version Control: Visible Meta Files (git diffs and merges depend on them)
   - Product and company name, only if new ones were given at scaffold time
   - Only with `-FastPlayMode`: Enter Play Mode Options on, Domain Reload off, Scene Reload on. Without it, Enter Play Mode settings are left untouched. The coding rule "reset mutable statics on Play" in `coding-guidelines.md` applies either way, so the project can switch later without new bugs.
   It never changes orientation, input handling, color space or target platform.
3. Ask the user to run **File > Save Project**, or do it yourself if you drive the Editor. Settings are written to `ProjectSettings/` only when Unity saves; until then they live in memory.
4. Run the `<Prefix>.Core.Tests` EditMode tests and confirm all 13 pass (if Test Framework was missing, install it and re-run the scaffold first). Close any open Prefab Mode stage first — a test run can write a stale copy over an open prefab.

The render pipeline is detected, not asked: if URP is in the manifest, Gameplay, UI and Editor reference the URP runtime assemblies. HDRP or a custom pipeline gets no pipeline references; add them to the layers that need them.

If you cannot reach the Editor, list these items under "still to do" in the report instead of claiming them, and do not make the first commit yet: the `.meta` files Unity generates for every new file and folder are part of that commit.

### Step 4 — Git

- **Git LFS:** if the scaffold left the LFS entries out (the `WARN` in Step 2), skip this bullet and tell the user why; do not add them back unless they ask for a migration. Otherwise check `git lfs version`. If it is installed, run `git lfs install --local` — the plain `git lfs install` edits the user's global git config, which this skill must not touch. If it is not installed, tell the user before committing: the generated `.gitattributes` routes binaries through LFS, so either they install Git LFS first, or you remove the `lfs` lines from `.gitattributes`. Otherwise binaries are committed as plain files and later show as modified.
- **No repository yet:** `git init -b main`. Make the first commit only after the user confirms, **on `main`**: `chore: initial project setup (folders, assemblies, settings, docs, rules)`. Then create and switch to `develop` (`git switch -c develop`), so both branches exist and point at the setup commit.
- **Existing repository:** do not switch branches or create `develop` on your own. Stage only the files this setup created (and their `.meta` files) — never `git add -A`, the tree may hold other people's work — and commit only after the user confirms. Whether to adopt the `main` + `develop` flow is the user's call.
- Optionally offer to configure the Unity smart-merge driver for this repository (`git config`, never `--global`), using the installed Editor's `UnityYAMLMerge` path. The exact commands are in the generated `docs/collaboration.md` §2a. Without it, `merge=unityyamlmerge` in `.gitattributes` silently falls back to a plain text merge.
- Add a remote or push only when the user gives you the remote.

### Step 5 — Fill in what only this project knows

Templates arrive with placeholders filled but project facts empty. Fill these briefly — and leave a section empty rather than invent content:

- `docs/README.md` — one line describing the game.
- `docs/ARCHITECTURE_MAP.md` — the "current contents" column (today: EventBus only).
- `docs/architecture-design.md` §4 "Growth triggers" — one or two triggers this game is likely to hit, if known.
- Any prose that still mentions a layer removed with `-Skip`.

**Existing-project path — the docs must describe this project, not the template:**

- **Merge every file listed under "Merge by hand".** Add a few lines to the existing `AGENTS.md` and `docs/README.md` that point to the new documents, written in the language those files already use. Add the missing `.gitignore` lines. Do not rewrite the project's existing rules.
- **Where a new rule contradicts an existing one, the existing one stays.** Typical cases: where decisions are recorded, the branch flow, who may edit shared files. Change the new document to say what the project does, and tell the user which rules you reconciled.
- **Work through the Adopted table at the top of `docs/coding-guidelines.md`.** For each row, read enough code to say whether the project follows the rule, and write that into the row: `followed`, or `not followed: <what the code does instead>`. List files already over the size limit under `architecture-design.md` §5. Do not change code to make a rule true — that is a proposal for the user (`docs/workflow.md`), not part of setup.
- `docs/ARCHITECTURE_MAP.md` — if it was written from the template, fill the table and the reference graph from the code. If the project already had one, leave it.
- Translate the new documents if the user asked for that in Step 1.

### Step 6 — Report

Keep it short, in this order:

1. **Created** — folder count, asmdef list, docs; existing files that were skipped.
2. **Chosen values** — prefix, product/company, removed layers, fast Play Mode; mark which were defaults. Add what was detected: stable branch, whether LFS entries were left out. On the existing-project path, add which rules the code follows, which it does not, and which files you merged by hand.
3. **Verified in Unity** vs. **not yet verified** — compile, Apply Defaults, tests. Never mark something verified because the code looks right.
4. **Git** — committed or not, current branch.

## Reference files

Read these only when the situation calls for them.

- `references/setup-decisions.md` — whether to drop or add layers; differences for 2D, target platforms, multiplayer and throwaway prototypes; the step-by-step path for adopting this structure in an existing project.
- `references/why-these-rules.md` — the incident behind each rule. Read it when the user asks "why does this rule exist?" or wants to change one, so they change it knowing what it prevents.
- `templates/` — the source text of every file the scaffold writes. `templates/docs/` is the single source of truth for the rules themselves; this file deliberately does not restate them.

## Adapting the conventions

The rules are opinionated on purpose: a consistent set is worth more than a perfect one. Teams that want different conventions should fork and edit `templates/` — for example, replace the `develop`-based flow in `templates/docs/collaboration.md` and the `ship-to-develop` skill with trunk-based development, or relax the file-size limits in `coding-guidelines.md`. Keep `scaffold.ps1`'s layer table and `architecture-design.md` §2 in sync when changing layers.
