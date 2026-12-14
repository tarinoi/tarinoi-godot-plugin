# Writing your own integration

**Version 0.1.1 – 2026-11-24**

> This copy of the Tarinoi documentation ships with version 0.3.0 of the plugin. The latest is at <https://tarinoi.app/docs/plugins/writing_your_own.html>.

This is what any Tarinoi client has to implement, independent of engine. It documents the data as it arrives from the [public API](https://tarinoi.app/docs/integrations/public_api.html) or a [Git remote](https://tarinoi.app/docs/integrations/git_remotes.html), the expression language, and the traversal rules the official plugins follow.

Write to this if you are on an engine we do not cover, on an engine version we no longer support, or if you simply want an integration shaped for your project rather than ours. All three official plugins are MIT licensed and are worked examples of everything below:

- [**Godot**](https://github.com/tarinoi/tarinoi-godot-plugin) – GDScript, SQLite-backed
- [**Unity**](https://github.com/tarinoi/tarinoi-unity-plugin) – C#, SQLite-backed
- [**Unreal Engine**](https://github.com/tarinoi/tarinoi-unreal-plugin) – C++, SQLite-backed

Code in this document is pseudocode. It maps straightforwardly onto GDScript, C#, C++, Rust, or whatever you are writing in.

---

## 1. The division of responsibility

| Tarinoi | Your integration | Your game |
|---|---|---|
| Authoring tool and data contract | Graph traversal and expression dispatch | Function implementations, variable scope, persistence, triggers, presentation |

Tarinoi is deliberately unopinionated. It does not ship a function library, does not know what fires a dialogue, and does not care what kind of game you are making. An integration is nearly stateless: it receives a start card, walks the graph, dispatches expressions to game-provided implementations, and hands back the card or cards to present to the player.

---

## 2. Getting the data

There are two paths, summarised in [Connecting to your project](overview.md#connecting-to-your-project):

**The public API** – authenticate with an API access token and page through the documents endpoint. Responses are newline-delimited JSON with a cursor, so sync can resume after an interruption and can be incremental afterwards. This is what the official plugins do.

**A Git remote** – clone or pull a repository Tarinoi keeps in sync on every commit, then read the files directly. It suits pipelines that already work with files and history.

### Repository layout (Git remote)

```
{projectId}/
  {branch}/
    .tarinoi/state.json           ← internal flush cursor; ignore
    boards/{collectionId}/
      collection.json             ← collection manifest
      manifest.json               ← bucket index
      b-000.json … b-{N}.json     ← card documents
    entities/{collectionId}/…     ← entity documents
    variables/{collectionId}/…    ← variable declarations
    functions/{collectionId}/…    ← function declarations
    lists/{collectionId}/…        ← list specifications
    templates/{collectionId}/…    ← card and entity templates
    folders/…
```

Bucket files are JSON **objects keyed by `document_id`**, not arrays. To load a collection, read every bucket listed in `manifest.json` and iterate the object's values.

`collection.json` is a document envelope whose **`document_id` is the collection's own ID**. The `collection_id` field on that same file refers to its parent, and should be ignored when populating a collections table.

### The document envelope

Every document, by either path, looks like this:

```json
{
  "document_id": "…",
  "collection_id": "…",
  "document_type": "card",
  "payload": { … }
}
```

Everything you need is in `payload`.

### The two layers

Content exists in two layers: **committed** content, and **uncommitted** author edits on top of it. Merge them on read, with three rules:

1. An uncommitted document beats the committed document with the same ID.
2. An **inactive** uncommitted document – archived, moved, or tombstoned – **suppresses** the committed one. Neither is returned.
3. Otherwise the committed document stands.

Expose a switch for committed-only reads. During development authors want to see their work in progress; a build should usually see what a player would see. The official plugins implement this filter in exactly one place, as a SQL fragment and an equivalent in-memory merge held to the same semantics by test. This is worth copying, because the rules are easy to apply inconsistently.

### Compatibility

Check the data version at load and refuse content that is newer than what your plugin can handle. It's worse to silently misread a newer format than to fail visibly at startup.

---

## 3. Document types

The tables below carry the fields traversal depends on. For the complete, annotated shape of every document type – including the templating model and the constraints on each field – see [Document schemas](https://tarinoi.app/docs/plugins/document_schemas.html).

> [!TIP]
> **Names live on the envelope, not in the payload**
>
> An entity, template, variable, function or list is named by **`identifier` on the document envelope**, not by a field inside `payload`. `entity_ref` on a card names an entity's `identifier`; `template_ref` names a template's; the leaf of `Var.group.name` is a variable's.

### Cards (`document_type: "card"`)

Found in `boards/`. Cards are the nodes of a dialogue graph.

| Field | Type | Meaning |
|---|---|---|
| `base_ref` | string | Built-in card type. See §4. |
| `structural` | boolean? | The card controls flow rather than presenting content. |
| `entity_ref` | string? | `identifier` of the speaking entity. |
| `input_pin` | TCardPin? | Condition required to enter this card. |
| `output_pins` | TCardPin[]? | Outgoing wires, each with an optional condition. |
| `output_selector` | string? | A call selecting an output pin by name or by `true`/`false` for a pass/fail pair, or a condition (`true`/`false`). See §5.5. |
| `connections` | string[]? | Wires to other cards. See §6. |
| `geo` | TCardGeometry | Position in the authoring tool. Drives choice order – see §7. |
| `shown_once` | boolean? | Once seen, stop offering this card. See §9. |
| `data` | object | Template-defined property values. May contain `Fn.*` expressions the runtime must evaluate as side effects. See §5.4. |
| `props` | `{name, data_type}[]`? | Ordered declaration of the properties in `data`. |

> [!WARNING]
> **`props` is an ordering hint and type index, not an inventory**
>
> `props` may not declare every key present in `data` – for instance when a template is updated after a card was authored. Never treat it as exhaustive.

### Entities (`document_type: "entity"`)

The entity's name is its envelope `identifier` – this is what `entity_ref` on a card names.

| Field | Type | Meaning |
|---|---|---|
| `dialog_capable` | boolean | If false, the entity does not speak. |
| `is_player_character` | boolean? | Marks the player. At most one per project. |
| `has_avatar` | boolean | Whether avatar images exist. |
| `avatar_refs` | TAvatarRef[] | Avatar variants. See §10. |
| `data` | object | Template-defined property values. |

### Function declarations (`document_type: "function-declaration"`)

A named call your integration dispatches to a game-provided implementation.

The function's name is its envelope `identifier`, and its collection's `identifier` is the group: together they form `Fn.group.name`.

| Field | Type | Meaning |
|---|---|---|
| `function_args` | TArgDeclaration[] | Argument names, data types and the value selectors (literal, variable, list, entity, context card) each accepts. |
| `function_returns` | string | `"string"`, `"number"`, `"boolean"`, `"void"`, `"any"`. |
| `function_effect` | string | `"pure"`, `"side-effect"`, or `"mutation"`. |

### Variable declarations (`document_type: "variable-declaration"`)

The variable's name is its envelope `identifier` – the leaf of `Var.group.name` – and its collection's `identifier` is the group.

| Field | Type | Meaning |
|---|---|---|
| `data_type` | string | `"string"`, `"number"`, or `"boolean"`. |
| `default_value` | any? | A suggestion. Scope, storage, and lifecycle belong to the game. |

### List specifications (`document_type: "list-spec"`)

The list's name is its envelope `identifier`.

| Field | Type | Meaning |
|---|---|---|
| `data_type` | string | Type of `value` in each option. |
| `list_options` | `{key, value}[]` | The enumeration. |

> [!WARNING]
> **List references resolve by identifier**
>
> A `list-reference` variable holds an option **key**, and you must look up the option by the list's machine identifier – not its label, and not its row order. Getting this wrong tends to produce a plausible-looking zero rather than an error, which is how it survives testing.

---

## 4. Card base types

| `base_ref` | `structural` | Meaning |
|---|---|---|
| `start` | yes | Entry point. Find them by filtering `base_ref == "start"`. A board may have several – authors use them as alternative entry points. |
| `line` | – | A line of dialogue. Speaker in `entity_ref`, text in `data.line`. |
| `blank` | – | Generic content card, template-defined `data` only. |
| `media` | – | References an authoring-support asset. See §10. |
| `jump` | yes | Transfers flow unconditionally. Destination `document_id` in `data.target`. See below. |
| `annotation` | – | Author note. No output pins, never presented. |
| `backdrop` | yes | Visual grouping device in the authoring tool. No output pins. |

Cards with neither `input_pin` nor `output_pins` – `annotation`, `backdrop` – are authoring artefacts. Skip them during traversal.

> [!WARNING]
> **A card link is not always an edge**
>
> A jump's destination lives in `data.target`, a property of sub-type `card-link` whose value is the target card's **`document_id`**, plain – no collection component, and no dotted token.
>
> Any template may declare a `card-link` property. A card imported from Articy points at its sub-flow's board with one. **Only a `jump` card follows its link as flow**; on any other base a card link is a cross-reference the author navigates. Decide from `base_ref`, never from the presence of a link.

---

## 5. Expressions

### 5.1 Grammar

Conditions and output selectors are serialised expression strings, in a deliberately restricted grammar:

- **Calls** – `Fn.collection.Name(arg1, arg2, …)`
- **Members** – `Namespace.group.name`
- **Boolean combinators** – `&&`, `||`, `!`, and parentheses

There are no arithmetic operators, no comparisons, and no string literals. Every value enters through a function call or a member lookup. An empty condition means unconditional.

Report a malformed expression **once** and degrade gracefully – cache the failure alongside successes, or a bad expression floods the log on every evaluation. Report only the first error per expression too; a derailed cursor generates cascading noise.

### 5.2 Variable references

```
Var.ferryman.met_the_ferryman
```

`Var` is the root namespace, the middle segment is the variable collection's `identifier`, and the leaf is the variable's own `identifier`. Resolve by looking up the declaration and asking the game for the current value.

> [!WARNING]
> **Resolve before coercing**
>
> A bare `Var.group.flag` used as a condition must be resolved to its **value** before being treated as a boolean. If your reference type is an object and your language treats any non-null object as truthy, every such condition silently becomes true. This is especially relevant for Godot.

Functions that need to *write* a variable receive the reference rather than the value – keep a located-but-unread reference type so an implementation can set as well as get.

### 5.3 Binding and dispatch

Your integration does not implement functions. It dispatches to implementations the game registers, keyed by collection identifier:

```
registry.bind_functions("flags", my_flags_impl)
registry.bind_variables("global", my_variables_impl)

fn evaluate_call(collection, name, args):
    impl = registry.functions[collection]
    if impl == null:
        error("no bindings registered for collection " + collection)
        return null
    return impl.invoke(name, args)
```

Bind against the collection's **machine identifier**, not its display label.

Prefer explicit dispatch – a `TryInvoke`-style switch – over reflection. Reflective call sites can be stripped by ahead-of-time compilers, so a reflective binding that works in the editor can fail in a shipped build.

Functions declared `side-effect` or `mutation` change game state. Call them in declaration order, never speculatively.

### 5.4 Function expressions in `card.data`

Any string value in `card.data` matching the `Fn.*` call pattern is a **side-effect expression**: a function to call when the card is committed to.

| Card kind | When to evaluate |
|---|---|
| NPC line | When the line is shown, before raising the line event. |
| Player choice | When the player **selects** it – never when choices are merely presented. Unchosen candidates must not have their functions run. |
| Blank / start / jump / structural | Immediately on traversal, before following connections. |

Evaluation order follows each property's position in `card.props`; expressions not listed in `props` come last, in whatever stable order your map iteration gives.

The token `Card.CurrentContextCard` may appear as an argument and must be passed the current card's full payload at evaluation time – the standard pattern for skill-check cards that read their own `data.threshold` or `data.skill`:

```
Fn.global.CheckSkill(Card.CurrentContextCard)
```

Return values from data expressions are discarded. Anything that should influence routing belongs in `output_selector`, not in `data`.

### 5.5 Output selectors

When a card has an `output_selector`, evaluate it once, when the flow reaches the card – after the card's own function calls (§5.4) – because its functions may have side effects. It is one of two things:

- **A single call** (the whole expression is one `Fn.…(…)`): its result names the pin.
- **Anything else is a condition**, evaluated as an input pin's is (§5.1), `&&` and `||` short-circuiting: its result is `true` or `false`.

Map the result to a pin name:

| Result | Pin |
|---|---|
| a string | the pin of that name |
| boolean `true` | `pass`; if the card has no `pass` pin, `true` |
| boolean `false` | `fail`; if the card has no `fail` pin, `false` |

Match names exactly and case-sensitively, against the pins the card has connections from: a pin with nothing wired to it is no match. The boolean rule applies only to a real boolean: a string `"true"` names the pin `true`, never `pass`. Use the pin to find the connection and advance. No matching pin is an error – report it and end the dialogue rather than guessing.

A selector that fails to evaluate is an error too, and so is a condition that isn't `true` or `false`. Unlike an input pin's condition, it never fails closed to `false`: following `fail` would hide the mistake. Report it and end the dialogue.

```
fn evaluate_selector(expression):
    ast = parse(expression)
    if ast is a single call:
        return evaluate(ast)                      # a pin name, or true/false
    result = evaluate(ast)                         # a condition, short-circuiting
    return result is boolean ? result : error

fn selector_pin(card, result):
    names = card.payload.connections.map(conn -> conn.split(">>")[0])
    if result is boolean:
        wanted = result ? ["pass", "true"] : ["fail", "false"]
        return wanted.first(name -> name in names)     # null if neither
    if result is string and result in names:
        return result
    return null
```

### 5.6 Values in line text

The `data.line` of a card whose `base_ref` is `line` may embed values, which the integration fills in when the line is shown:

```
Welcome back, {{ Var.player.name }}. That makes you {{ Ls.global.titles.sir }}.
```

Only that property interpolates. In any other property, and on any other base, `{{` is plain text.

**Finding them.** Scan left to right. `\{{` is an escape: emit a literal `{{` and carry on. Otherwise `{{` opens an interpolation, and the first `}}` after it closes it. Whitespace inside the braces is ignored.

**What they hold.** Tarinoi's editor writes one reference per interpolation:

| Reference | Value |
|---|---|
| `Var.collection.name` | The variable's current value (§5.2). An unset variable reads as `""`, `0` or `false` by its declared type. |
| `Ls.collection.list.key` | The list option's `value`. |

Render strings as they are, numbers in their shortest decimal form, booleans as `true` and `false`, and null as empty.

**When something is wrong**, the dialogue must carry on; report the problem once, not on every display. The editor flags a malformed or unknown reference but still saves it, so expect both. Show a malformed interpolation as written, braces included, and an unknown reference as empty text.

Never treat anything inside these braces as a side-effect expression (§5.4): a line may be displayed any number of times.

**Compatibility.** An integration that doesn't implement this shows the braces as written. Lines are stored as before, and `data_version` is unchanged.

---

## 6. Connections and end of flow

`connections` is an array of wire strings:

```
"{sourcePinName}>>{targetCardId}"
```

The reserved target `"flow:end"` terminates flow instead of advancing:

```
"default>>flow:end"
```

```
parts   = connection.split(">>")
from_pin = parts[0]        # "default", "yes", "no", …
to_card  = parts[1]        # a document_id, or "flow:end"
```

---

## 7. Choice order

When several targets are offered, present them in **ascending `geo.y`** – the vertical position authors gave the cards in the graph editor is how they express intended display order.

```
choices = active_pins
    .map(pin -> resolve_target(card, pin.name))
    .filter(target -> target != null and target != END_FLOW)
    .sort_by(target -> target.payload.geo.y)
```

Make the sort **stable**, with source order as the tiebreaker, or cards sharing a Y coordinate will reorder between runs.

---

## 8. Traversal

```
fn run_dialogue(start_card_id):
    card = load_card(start_card_id)
    assert card.payload.base_ref == "start"

    while true:
        card = advance(card)
        if card == null:
            break                # end of flow
        present(card)            # the game renders it

fn advance(card):
    if card.payload.base_ref == "jump":
        return load_card(card.payload.data["target"])      # a document_id

    pins = card.payload.output_pins ?? []
    if len(pins) == 0:
        return null              # no exits

    if card.payload.output_selector:
        pin_name = selector_pin(card, evaluate_selector(card.payload.output_selector))   # §5.5
        return follow_pin(card, pin_name)

    candidates = pins
        .map(pin -> { pin: pin, target: peek_target(card, pin.name) })
        .filter(c -> c.target != null)
        .filter(c -> not is_spent_shown_once(c.target))    # before conditions – see §9
        .filter(c -> evaluate_condition(c.pin.condition))

    if len(candidates) == 0:
        return null              # dead end

    ordered = candidates.sort_by(c -> c.target.payload.geo.y)
    pc      = ordered.filter(c -> is_player_line(c.target))
    if len(pc) > 0:
        # A choice set. A non-player line mixed into it is an authoring
        # error: warn, and leave it out.
        if len(pc) == 1:
            return follow_pin(card, pc[0].pin.name)
        chosen = await player_chooses(pc)
        return follow_pin(card, chosen.pin.name)

    # A non-player set is not a menu: the conditions are how the author
    # picks the line, and the topmost match is the one the player hears.
    return follow_pin(card, ordered[0].pin.name)

fn is_player_line(card):
    mode = card.payload.line_mode          # "pc" | "npc" | "inherit" | absent
    if mode == "pc":  return true
    if mode == "npc": return false
    speaker = entity(card.payload.entity_ref)
    return speaker != null and speaker.payload.is_player_character == true

fn follow_pin(card, pin_name):
    conn = card.payload.connections.find(c -> c.split(">>")[0] == pin_name)
    if conn == null:
        return null
    target = conn.split(">>")[1]
    return target == "flow:end" ? null : load_card(target)
```

Several non-player lines whose conditions all pass are **not** a menu – show the first in `geo.y` order. Only player lines are offered as choices; whether a line is the player's is its `line_mode` when set to `pc` or `npc`, and otherwise the speaking entity's `is_player_character` flag. In-app playback follows the same rule, so an author who verified a branch there expects the same line in the game.

Guard against loops: a card that re-enters itself within one traversal step without presenting anything will hang your game. The official plugins keep a per-traversal visited set for this, separate from the seen-card history in §9.

---

## 9. Seen cards and `shown_once`

Two behaviours depend on knowing what the player has already been shown: a `visited` flag on each choice, so games can dim options already taken, and the author-facing **shown once** flag.

Keep this **stateless in the integration**. Ask the game for a dialogue's seen set when the dialogue starts, keyed by the start card's ID, and hand the updated set back when it ends. Persistence is the game's responsibility.

A card joins the seen set when the player **actually sees it** – an NPC line when displayed, a player line when chosen. Offered but not taken does not count.

`shown_once: true` on a card means: once seen, it is no longer a valid continuation. It is spent when both hold – the flag is set, and its ID is already in the seen set. A spent card is skipped wherever traversal would otherwise go to it, and **its functions do not run**, because the player never saw it.

- **Offered alongside others** – dropped from the choice set, *before* its entry condition is evaluated. Order matters: a spent card's condition must never run.
- **Last option standing** – followed directly, no choice UI.
- **Only way forward** – the dialogue ends, as an ordinary dead end.

### Dead ends

A card with nowhere valid to go should end the dialogue and log an error, handing the player back to the game rather than leaving them stuck. Treat every cause the same way – no connections, no connection naming a target, all conditions false, all remaining candidates spent – but name the card and the case in the message, so the cause stays identifiable.

---

## 10. Assets

**Avatars** are listed in `avatar_refs`:

```json
{ "variant": "default", "link": "ferryman--default", "version": 3 }
```

`link` has the form `{entityIdentifier}--{variant}` and is the `identifier` of the avatar-wrapper document holding that image.

**Avatars in Tarinoi are 320×320 authoring aids, not game-ready art.** If you want to use them, you can, but we expect that real in-game art ships through your art pipelines, and your dialogue UI should look them up there.

**Media cards** (`base_ref: "media"`) carry a `clio://` URL in `data.media_link`. These are writers' reference images – moodboards, illustrations, references, and such, and they are downsampled and compressed for efficient use in the editor. They are not intended for in-game assets. Read them for authoring context if you are building editor tooling; do not serve them to players.

---

## 11. Generating bindings

The official plugins generate typed stubs from the function, variable, list, and entity declarations, and it is the single highest-value piece of tooling in either. This turns "an author renamed a function" from a runtime failure into a compile error.

What to generate:

| Output | Contents |
|---|---|
| Functions | One class per collection, one overridable stub per declared function |
| Variables | One class per collection, a typed member per variable with the author's default, plus overridable get/set accessors |
| Lists | Constants for every option key |
| Entities | Constants for every entity identifier |

Two things worth copying:

**Make everything overridable, symmetrically.** If function methods are virtual but variable accessors are not, a game that wants variables to come from its save system needs to abandon the generated class entirely and give up the typed members and defaults. 

**Never overwrite game code.** Generate into a dedicated directory, have games implement in a separate one by deriving, and provide a validate-only mode that reports drift without writing.

---

## 12. What the integration does not own

| Concern | Owner |
|---|---|
| Which dialogue fires when | Game |
| Variable scope and persistence | Game |
| Function implementations | Game |
| Player input and choice UI | Game |
| VO, audio, camera, animation | Game |
| Avatar selection and presentation | Game |
| Long-term seen-card history | Game (you provide the interface and a short-term default) |
| In-game media assets | Game |

The job is: **walk the graph, dispatch expressions, return cards.** Everything else belongs to the game.

---

## Next

[Document schemas](https://tarinoi.app/docs/plugins/document_schemas.html) gives the annotated JSON Schema for every document type, plus how a template's `props` relate to an instance's `props` and `data`.

[Adapting a plugin](https://tarinoi.app/docs/plugins/adapting.html) covers how the two official implementations are laid out, which layers port cleanly, and the specific mistakes we made building them.
