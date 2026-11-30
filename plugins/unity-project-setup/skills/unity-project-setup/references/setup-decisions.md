# Setup decisions — layers, variants, existing projects

## When a layer can be left out

| Layer | Safe to drop when | What happens if dropped |
|---|---|---|
| Core | Never | Every other layer builds on it. Pure C# rules, contracts and events are what make EditMode testing possible. |
| Data | Very small games whose numbers all live as code constants | No ScriptableObject tuning; every balance change is a recompile. |
| Gameplay | Never | |
| UI | Prototypes with almost no UI (a one-line HUD) | UI code ends up in Gameplay. Split it out once the UI grows. |
| Persistence | Games with no saving at all | When saving arrives: the save interface goes in Core, its implementation in a new Persistence layer. |
| Bootstrap | Never | Without a composition root, singletons creep in. |
| Editor | Never | `ApplyProjectSettings` lives here. |
| Core.Tests | Never | |

When in doubt, keep the layer. An empty asmdef costs almost nothing; splitting a layer out of an established codebase later costs a lot.

## Layers to add (only on request)

- **Gameplay.Tests (PlayMode)** — when physics or coroutines need automated tests. Not included by default; MonoBehaviours are verified by playing.
- **Net** — multiplayer. Implements Core contracts (`INetSession`, …) and sits at the same level as Gameplay. Gameplay talks to it through interfaces, never by direct reference.
- **Feature sub-assemblies** (`Game.Gameplay.<Feature>`) — only when compile times become a problem. Start with folders inside a layer; keep asmdefs at layer granularity.

## Variants by genre and form

- **2D** — URP's 2D Renderer uses the same assembly reference (`Unity.RenderPipelines.Universal.Runtime`). 2D physics stays inside Gameplay.
- **Target platform** — the structure is platform-neutral. Mobile, PC, console and web projects get the same folders, layers and rules, and the skill sets nothing platform-specific (orientation, input handling, color space, quality, build targets). Those stay as the project already has them.
- **Throwaway prototype (a day or two)** — ask once whether to leave out the optional layers (`-Skip "Data,UI,Persistence"`), which keeps Core, Gameplay, Bootstrap, Editor and Core.Tests. If it might become a real project, scaffold everything.
- **Addressables / Localization** — when adopted, add the package's assembly reference only to the layers that need it (e.g. Localization in UI only). Do not pre-add them.

## Adopting in an existing project

For a project that already has code, whether it sits in `Assembly-CSharp` or in layer folders of its own:

1. **Docs and rule files first, with `-DocsOnly`.** It writes `AGENTS.md`, `CLAUDE.md`, `docs/`, `.editorconfig`, the git files and `ship-to-develop`, and nothing under `Assets/`. The rules arrive marked as *adopted*: the templates describe a project that started from them, so until a rule has been checked against the code, the code wins. A rule set that contradicts the code is worse than none — the next agent starts "fixing" the project toward it. Go through the Adopted table in `docs/coding-guidelines.md` (SKILL.md Step 5) before treating any rule as in force.
2. **Merge, never skip silently.** Existing files are not changed. The scaffold lists the ones that leave the setup incomplete (`MERGE` lines); add the pointers and missing lines by hand, and keep the project's own rule wherever the two disagree.
3. **Git follows the repository.** The stable branch name is read from the repository. LFS entries are left out when binaries are already committed without LFS; moving them into LFS is a history migration the user must ask for.
4. **Starter code is not added.** `-DocsOnly` writes no `EventBus`, no composition root and no settings menu. A project that wants the event bus copies it from `templates/code/Core/` as a decision of its own, with its tests.

A project whose own scripts all sit *outside* the layer folders can take the full scaffold instead: the layers are created empty beside the old code, which stays in `Assembly-CSharp`. Pass `-Adopted` so the rule docs are marked the same way, and work through the same table.

Moving existing scripts into the layers is a separate, later piece of work:

1. **Map before moving.** Show a table assigning every script to a layer and get approval. Do not move files yet.
2. **One asmdef at a time, Core first.** An asmdef captures everything below its folder at once. Confirm zero compile errors after each one.
3. **Preserve GUIDs.** Move scripts inside the Unity Editor, or move each `.cs` together with its `.meta`. A changed GUID breaks every scene and prefab reference to that script (Missing Script).
4. **Break cycles with interfaces.** asmdef references cannot be bidirectional; when two layers need each other, lift the interface into Core.
