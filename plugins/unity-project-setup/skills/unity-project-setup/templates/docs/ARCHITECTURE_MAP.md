<!-- Written by the unity-project-setup skill. Keep this line: a later run uses it to recognise the file. -->
# {{PRODUCT_DISPLAY}} — Architecture map

- **Created** {{DATE}}
- **Purpose** Shows how the code is structured today and how a session flows. This is a structural map, not a progress log. Principles and reasons live in [architecture-design.md](architecture-design.md).
- When you add or move a class, update the tables here in the same change.

## 1. Glossary

- **EventBus** — Event bus that passes `IGameEvent` structs through `Publish<T>` / `Subscribe<T>`. Not a global singleton: the composition root creates one and injects it.{{NEW}}
- **Composition root** — {{COMPOSITION_ROOT}}. The only place that creates services and runtime objects and wires them together.
- (Add the game's own terms here as they appear.)

## 2. Current contents by layer

| Assembly | Current contents |
|---|---|
| `{{PREFIX}}.Core` | `IEventBus`, `EventBus`, `IGameEvent` and `GameBootedEvent` (`GameEvents.cs`) |{{NEW}}
| `{{PREFIX}}.Data` | (empty) |{{NEW}}
| `{{PREFIX}}.Gameplay` | (empty) |{{NEW}}
| `{{PREFIX}}.UI` | (empty) |{{NEW}}
| `{{PREFIX}}.Persistence` | (empty) |{{NEW}}
| `{{PREFIX}}.Bootstrap` | `GameBootstrapper` (creates the EventBus only) |{{NEW}}
| `{{PREFIX}}.Editor` | `ApplyProjectSettings` (Tools > Project Setup > Apply Defaults) |{{NEW}}
| `{{PREFIX}}.Core.Tests` | `EventBusTests` |{{NEW}}
| (one row per assembly this project has) | (fill in from the code: the main classes in each) |{{ADOPT}}

Reference direction follows the diagram in architecture-design §2. If the real graph diverges, draw it here.{{NEW}}
Draw the real reference graph here. The diagram in architecture-design §2 is the template's target, not a description of this project.{{ADOPT}}

## 3. Flow

(Add state and sequence diagrams here once the game flow exists)
