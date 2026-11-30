<!-- Written by the unity-project-setup skill. Keep this line: a later run uses it to recognise the file. -->
<!-- Adopted into an existing project: the existing code wins where it differs from these rules. Keep this line: a later run uses it to keep restored documents adopted. -->{{EXISTING}}
# Coding guidelines

- **Created** {{DATE}}
- Only the rules you need while writing or reviewing code. Structure and its reasons are in [architecture-design.md](architecture-design.md); branches, commits and parallel work are in [collaboration.md](collaboration.md).
{{EXISTING}}
> **Adopted into an existing project ({{DATE}}).** These rules came from a template. Where the existing code does something else, the existing code wins until the user decides otherwise: do not refactor toward these rules on your own, and write new code the way the code around it is written. The table records what this project actually does; keep it current.{{EXISTING}}
>{{EXISTING}}
> | Rule | In this project |{{EXISTING}}
> |---|---|{{EXISTING}}
> | Event bus (§1) | not followed: the template's `IEventBus` was not added. Keep the project's own way of connecting layers |{{ADOPT}}
> | Event bus (§1) | partly: `IEventBus` was added by the setup, but the existing code does not use it. Do not rewire existing code onto it; new code in the layers may use it |{{EXISTING_NEW}}
> | Read / write interface split (§1) | not checked |{{EXISTING}}
> | Naming (§2) | not checked |{{EXISTING}}
> | XML summaries, tunables and player-facing strings (§2) | not checked |{{EXISTING}}
> | Unity pitfalls (§3): unsubscribing, static state reset on Play | not checked |{{EXISTING}}
> | File size limits (§4) | not checked (files over 400 lines go under architecture-design §5) |{{EXISTING}}
> | Tests for every Core change (§5) | not checked |{{EXISTING}}
>{{EXISTING}}
> Write each status as `followed`, `partly: <where not>`, `not followed: <what the code does instead>` or `does not apply yet`, and add a row for any other rule here the code does differently.{{EXISTING}}

## 1. Structure

- **Connect loosely through the event bus.** `IEventBus.Subscribe<T>` / `Publish<T>` (T : `IGameEvent`). Events are `readonly struct`s.
- **A new signal gets a new event.** Squeezing it into a similar existing event makes that event's other subscribers fire at the wrong time.
- **Always unsubscribe.** Keep the `IDisposable` returned by `Subscribe` and `Dispose` it in `OnDestroy`:
  ```csharp
  private IDisposable _onBooted;

  public void Init(IEventBus bus) => _onBooted = bus.Subscribe<GameBootedEvent>(OnBooted);

  private void OnDestroy() => _onBooted?.Dispose();
  ```
- **Split interfaces into read and write.** `I*View` / `I*Reader` versus `I*Control` / `I*Writer`. One class may implement both, but callers see only the narrow one they need.
- **One home for every rule and formula.** Compute displayed values and applied effects with the same Core function (prevents "the UI shows X, the game applies Y").

## 2. Style

- An XML `<summary>` on every class, public method and public property, in the team's working language: intent, side effects and when it is called — briefly. Test methods are the exception: their name states the behaviour under test.
- Names: private fields `_camelCase`, static private `s_camelCase`, public properties and methods `PascalCase`, interfaces prefixed with `I`. `.editorconfig` enforces these.{{NAMING}}
- Names: private fields `_camelCase`, static private `s_camelCase`, public properties and methods `PascalCase`, interfaces prefixed with `I`. (`.editorconfig` does not enforce these in this project.){{NO_NAMING}}
- Namespaces match the assembly name (`{{PREFIX}}.Core`, `{{PREFIX}}.Gameplay` …). Subfolders become sub-namespaces.
- Mark tunable numbers with a `// Tune here` comment, and move them to a Data ScriptableObject where practical.
- Player-facing strings live in one place (a `UiText` class or a Localization table).
- Multi-line UI strings use `\n`, not literal line breaks in source. A real line break inside a regular interpolated string is a compile error.
- When you need a new state variant, first consider a single flag on the existing controller that branches at its entry point (it reuses the existing event wiring) before building a new state machine. When flags start conflicting, follow the growth triggers in architecture-design §4.

## 3. Unity pitfalls (mandatory)

- **One input path.** Use the input handling the project already uses (Input System package, legacy `UnityEngine.Input`, or an input plugin) everywhere; don't mix two for the same action.
- If the project uses uGUI, when creating it at runtime:
  1. Clicks need an `EventSystem` with the input module that matches the project's input handling (`InputSystemUIInputModule` for the Input System package, `StandaloneInputModule` for legacy Input).
  2. `AddComponent<Button>()` does not set `targetGraphic` — assign it yourself.
  3. A `Button`'s ColorTint overwrites `Image.color` as soon as it is active — put background colors in the `ColorBlock`.
- **Inside `{{PREFIX}}.*` namespaces, write `UnityEditor.Editor` in full.** The Editor assembly's namespace is `{{PREFIX}}.Editor`, so a bare `Editor` (as in `class FooInspector : Editor`) resolves to that namespace and fails with `CS0118: 'Editor' is a namespace but is used like a type`. Write `: UnityEditor.Editor`, or alias it: `using UnityEditorBase = UnityEditor.Editor;`.
- **Values serialized in scenes and prefabs beat code defaults.** Changing a field initializer does not affect scenes that already saved the field.
- **Write code that survives Domain Reload being off.** Fast Enter Play Mode may be on in this project (Project Settings > Editor > Enter Play Mode Settings), and then static fields keep their values between Play sessions. Any mutable static field (state, not a cache) gets a reset method that runs when Play starts — harmless when Domain Reload is on:
  ```csharp
  [RuntimeInitializeOnLoadMethod(RuntimeInitializeLoadType.SubsystemRegistration)]
  private static void ResetStatics() { s_instance = null; }
  ```
- **Never change ScriptableObject values from code during Play.** The change survives in the asset after Play stops. Experiment on an `Instantiate`d copy.
- When a value must be forced without side effects, do not call a wrapper that raises an event every frame; give the class a separate silent setter for that case.

## 4. File size

- **Past 400 lines,** look for a responsibility to split out — and split before adding the next feature to that file. Never exceed 700 lines.
- **Anything that multiplies gets one file per kind from the start:** one file per behaviour, per pattern, per screen, rather than one growing file. Do not grow a single file by appending `case`s.
- Split in this order: ① pure calculations → Core (with tests) ② progress and flow → a plain C# `*Director` ③ presentation → event subscribers. `partial class` is a last resort (it splits the file, not the responsibility).
- **Do not move or rename scripts referenced by scenes or prefabs.** If you must, do it inside Unity, or move the `.cs` together with its `.meta` so the GUID survives.
- **When refactoring, keep event publish order and public signatures unchanged.** Subscribers depend on the order.

## 5. Tests

- Core (pure C#) is covered by EditMode tests. Adding a class or method to Core means adding tests for it.
- MonoBehaviours (Gameplay, UI) are verified by playing.
- Before running tests, make sure the Editor is not in Play Mode and no Prefab Mode stage is open (a test run can overwrite the open prefab with a stale copy).
- If you changed code somewhere Unity cannot run, say explicitly that compile and Play verification are still pending.
- How to run them: with the Editor open on the project, **Window > General > Test Runner > EditMode** (or the Editor bridge your agent has). With the Editor closed, batch mode: `Unity -batchmode -projectPath . -runTests -testPlatform EditMode -testResults <file> -logFile <file>` (no `-quit`; exit code 0 and `result="Passed"` in the results file mean success). Never start a second Unity on a project that is already open: it exits with code 1 and no explanation.
