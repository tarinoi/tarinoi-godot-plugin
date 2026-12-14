# Game Engine Plugins

**Version 0.4.0 – 2026-12-14.** Covers the Godot, Unity and Unreal Engine plugins at 0.3.0.

> This copy of the Tarinoi documentation ships with version 0.3.0 of the plugin. The latest is at <https://tarinoi.app/docs/plugins/>.

Tarinoi publishes three official plugins: for **Godot**, **Unity** and **Unreal Engine**. They pull authored content out of a Tarinoi project and into your game, walk the dialogue graph, and call into your code. They do not try to be a dialogue system.

> [!WARNING]
> **Pre-1.0**
>
> All three plugins are at **0.3.0**. The API is not stable yet, and it will change before 1.0 without a deprecation period. Pin a version, read the changelog before upgrading, and expect to adjust call sites. Until 1.0 we support only the engine versions listed below.

---

## They are reference implementations

The plugins are MIT licensed, and we mean that in the strongest sense. They are **yours to build on, modify, take apart, take inspiration from, and incorporate into your own work** – shipped or not, credited or not, under whatever license your game uses.

That is not a fallback for when the plugins fall short. It is the intended use. We wrote them to be read: the traversal logic, the expression evaluation, and the sync layer are all plain, commented code with no framework around them. If you find yourself wanting different behaviour, please go ahead and fork them.

If you are outside our supported engine versions, or on an engine we do not cover at all, start from [Writing your own integration](writing_your_own.md) – it documents the data contract the plugins implement, so you can build one that fits your project instead of bending ours.

---

## What they do

| | |
|---|---|
| **Connect** | Authenticate against a Tarinoi project with an API token. |
| **Sync** | Pull documents into a local SQLite database, incrementally. Content lives on the player's machine, not behind a network call at runtime. |
| **Expose** | Give you typed access to cards, entities, variables, functions, and lists. |
| **Traverse** | Walk a dialogue graph from a start card: evaluate entry conditions, resolve output selectors, order and filter choices, follow jumps, detect dead ends. |
| **Dispatch** | Evaluate authored expressions (`Fn.combat.RollSkill(...)`, `Var.ferryman.met`) against implementations *you* register. |
| **Hook in** | Raise events – a line is ready, choices are ready, the dialogue ended – and take `advance()` and `select_choice()` back from you. |
| **Generate** | Emit typed binding stubs from the authored declarations, so a renamed function is a compile error rather than a runtime surprise – and, for Tarinoi's own [core functions](https://tarinoi.app/docs/guide/core_functions.html), a reference implementation you own and can adapt. |

The plugins are **stateless**. The runtime holds only the dialogue currently playing. Nothing is retained between dialogues, and nothing is written to disk except the synced content itself.

---

## What the plugins deliberately do not do

Every row here is something we expect you to build. The right-hand column is the affordance we give you to build it on.

| Not provided | Build it on |
|---|---|
| A dialogue UI you would ship | `line_ready` / `LineReady` / `OnLineReady`, `choices_ready` / `ChoicesReady` / `OnChoicesReady`, `dialogue_ended` / `DialogueEnded` / `OnDialogueEnded`. The bundled dialogue strip is a debug view – plain, unstyled, and not meant for players. |
| Save / load, or any persistence | The history store interface, for seen-card tracking. Everything else – variable values, which dialogues have run – is yours. |
| Variable storage or scope | Binding a variable collection. The plugin asks you for a value and hands you a new one; where it lives, and whether it is global, per-scene, or per-save, is your decision. |
| A function library | Binding a function collection. Tarinoi has no opinion about what `Fn.combat.RollSkill` means. The one exception is the [core set](https://tarinoi.app/docs/guide/core_functions.html) – flags, counters, text – which has fixed semantics; see the roadmap below. |
| Deciding when dialogue starts | Trigger components that notice and tell you, plus `start_dialogue()` / `StartDialogueAsync()` / `StartDialogue()` when you decide. |
| Audio playback, camera work, character animation, lip sync | The line event carries the entity and the card payload; drive your own systems from it. |
| Game-ready art | Avatars in Tarinoi are 320×320 authoring aids and media cards are writers' reference images. Neither is a shippable asset – the plugins can place them as placeholders so your artists see what goes where, but your pipeline supplies the real thing. |
| Choice timers, typewriter effects, history logs, skip/auto modes, branching visualisers | All of it. These are game design decisions, and putting our answer in your way would cost you more than it saved. |

---

## On the roadmap

Two things are absent from the plugins today because the platform work comes first, not because we think they belong to your game. Both are planned as **core Tarinoi features on our higher paid tiers, targeted for 2027**:

| Planned | What it will mean |
|---|---|
| **Localization** | Authored content translated and delivered per locale, rather than coming down only in the language it was written in. Plugin support will follow the platform feature. |
| **Voice-over** | VO managed alongside the lines it belongs to, so a plugin can hand your game the audio for a line instead of leaving you to match filenames to card IDs yourself. |

Until then, content arrives in the language it was authored in, and the line event gives you the card payload to hang your own VO references on; you will need to build the implementations for your game.

The [core functions](https://tarinoi.app/docs/guide/core_functions.html), by contrast, are already in all three plugins: **Regenerate Bindings** writes a reference implementation of `Fn.tarinoi.*` into your project, once, as a file you own – so what an author verified in playback holds in the engine, and you can still route the reads and writes through your own save system.

---

## What we intend

**Minimal and data-focused, on purpose.** The plugins connect, sync, traverse, and dispatch. We do not plan to grow them into dialogue frameworks with themed UI kits, portrait systems, or effect libraries. If that changes, it will arrive as something separate you can ignore.

**Easy where we can be.** If you are on a supported engine and version, we intend the path from install to a line of dialogue on screen to be as short as we can make it. That is what the getting-started guides are measured against.

**Adaptable where we cannot.** If you are outside that, the source is the product. We would rather write a clear data contract and a readable implementation than pretend to support every engine and version combination that exists.

**Unopinionated about your game.** Tarinoi does not know whether you are making a point-and-click adventure, a strategy game with diplomatic exchanges, or a RPG with thousands of variables gating content on player choices. The division is: Tarinoi owns authoring and the data contract, the plugin owns traversal and dispatch, and your game owns everything the player actually experiences.

---

## What we commit to

**We maintain the plugins and keep them current with their engines**, within a reasonable timeframe of a new engine release. When Godot, Unity or Unreal ships a version that breaks the plugin, fixing it is our job.

**We do not have the capacity to maintain plugins for older engine versions.** If you are pinned to an older engine – as many shipping projects reasonably are – the plugin source is MIT and the [data contract](writing_your_own.md) is documented precisely so you can maintain a version that suits you.

**We keep the data contract documented and versioned.** The synced document format is checked against a compatibility version at load time; a plugin that is too old to read current content says so rather than misbehaving.

---

## Connecting to your project

Plugins pull content out of a Tarinoi project into your engine directly – there is no export step. Your content is reachable in one of two ways.

**The [public API](https://tarinoi.app/docs/integrations/public_api.html).** The plugin authenticates with an API access token and calls the read endpoints directly. Generate a token in Tarinoi, paste it and the project's documents URL into the plugin's settings, and it can pull the latest content on demand. Generate the token from within Tarinoi – **app menu → Integrate**, or **Integrations → API Keys** from the hub – where the documents URL is shown alongside it. That document also covers how tokens are scoped and revoked.

**A [Git remote](https://tarinoi.app/docs/integrations/git_remotes.html).** The project is linked to a Git repository that Tarinoi keeps in sync on every commit, and a pipeline can clone or pull it directly with no API token at all. This suits pipelines that already work in terms of files and history rather than API calls.

The two are independent and can be used together – a CI pipeline might pull from the Git remote for build automation while an in-editor plugin uses the API for on-demand refresh during development.

**If you are unsure, start with the API.** It needs no Git setup and is the faster path to a working connection. Move to a Git remote if and when your pipeline already expects a file-based, versioned checkout, or when you need history rather than current state.

All three official plugins sync over the API, and all store the token outside your project directory so it cannot be committed or shipped in a build. See the guide for each engine for details on configuring their respective plugins.

---

## Supported versions

| Engine | Supported | Distribution | Guide |
|---|---|---|---|
| **Godot** | Latest stable 4.x only | [GitHub release](https://github.com/tarinoi/tarinoi-godot-plugin/releases/latest) – copy `addons/` into your project | [Godot plugin](godot.md) |
| **Unity** | Unity 6 (6000.0) and newer | [GitHub](https://github.com/tarinoi/tarinoi-unity-plugin) – install by Git URL through the Package Manager | [Unity plugin](https://tarinoi.app/docs/plugins/unity.html) |
| **Unreal Engine** | Unreal Engine 5.8 and 5.9, C++ projects | [GitHub](https://github.com/tarinoi/tarinoi-unreal-plugin) – copy or clone into your project's `Plugins` folder | [Unreal Engine plugin](https://tarinoi.app/docs/plugins/unreal.html) |

While the plugins are pre-1.0, support means **the latest stable release only** (for Unreal Engine, the latest two: 5.8 and 5.9) – there are no backports to earlier Godot 4.x point releases, to Unity 2022 LTS, or to Unreal Engine before 5.8.

From 1.0 onward the policy becomes **the current stable release and the one before it**.

Engines we do not have official plugins for are covered by [Writing your own integration](writing_your_own.md). We are glad to link to community plugins and would love to hear about yours.

---

## Where to go next

- **[Godot plugin](godot.md)** – install, configure, and play dialogue in a Godot 4 project.
- **[Unity plugin](https://tarinoi.app/docs/plugins/unity.html)** – the same, for Unity 6.
- **[Unreal Engine plugin](https://tarinoi.app/docs/plugins/unreal.html)** – the same, for Unreal Engine 5.8 and 5.9.
- **[Writing your own integration](writing_your_own.md)** – the engine-agnostic data contract: document types, expressions, traversal rules.
- **[Adapting a plugin](https://tarinoi.app/docs/plugins/adapting.html)** – how the three implementations are structured, which parts port cleanly, and the mistakes we already made so you do not have to.
- **[Public API](https://tarinoi.app/docs/integrations/public_api.html)** and **[Git remotes](https://tarinoi.app/docs/integrations/git_remotes.html)** – the two ways a plugin reaches your content, in detail.
