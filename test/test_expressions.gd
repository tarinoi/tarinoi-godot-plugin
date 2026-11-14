extends GutTest

# Evaluation (§5.1), line values (§5.6) and entity fields (§5.7). Cases follow
# evaluateExpression.spec.js, evaluateInterpolation.spec.js and
# entityFields.spec.js in the Tarinoi app, and the worked examples in §5.6.


class FakeFunctions:
	var calls: Array = []

	func check() -> bool:
		calls.append("check")
		return true

	func half(n: Variant) -> float:
		return float(n) / 2.0

	func greeting() -> String:
		return "Well met"

	func shout(s: Variant) -> String:
		return str(s) + "!"

	func bump() -> int:
		calls.append("bump")
		return 1

	func echo(v: Variant) -> Variant:
		return v


class FakeVariables:
	var values: Dictionary = {}

	func get_variable(variable_name: String) -> Variant:
		return values.get(variable_name)

	func set_variable(variable_name: String, value: Variant) -> void:
		values[variable_name] = value


const TEMPLATE := {
	"props": [
		{"name": "rank", "data_type": "number"},
		{"name": "title", "data_type": "string"},
		{"name": "brave", "data_type": "boolean"},
		{"name": "faction", "data_type": "string", "sub_type": "list-reference", "ref_data_type": "string"},
		{"name": "mood", "data_type": "string", "sub_type": "variable-reference", "ref_data_type": "number"},
		{"name": "aliases", "data_type": "array", "props": []},
		{"name": "stats", "data_type": "dictionary", "props": [{"name": "score", "data_type": "number"}]},
	],
}

var _fn: FakeFunctions
var _g: FakeVariables
var _p: FakeVariables
var _disp: Dispatcher


func before_each() -> void:
	var reg := BindingRegistry.new()
	_fn = FakeFunctions.new()
	_g = FakeVariables.new()
	_p = FakeVariables.new()
	reg.bind_function_collection("g", _fn)
	reg.bind_variable_collection("g", _g)
	reg.bind_variable_collection("p", _p)
	_disp = Dispatcher.new(reg)
	_g.values = {"trust": 3, "name": "Ada", "met": true}
	_p.values = {"name": "Ada", "level": 7, "brave": true, "title": ""}
	_disp.set_variable_types({
		"g.trust": "number", "g.name": "string", "g.met": "boolean", "g.none": "string",
		"p.name": "string", "p.level": "number", "p.gold": "number", "p.brave": "boolean",
		"p.title": "string", "p.nickname": "string",
	})
	_disp.set_function_effects({
		"g.check": "pure", "g.half": "pure", "g.greeting": "pure", "g.shout": "pure",
		"g.bump": "mutation", "g.echo": "pure",
	})
	_disp.set_lists({
		"global/tiers": [{"key": "top", "option_value": "gold"}],
		"global/factions": [{"key": "guild", "option_value": "The Guild"}],
	})
	_disp.set_entities({
		"character/npcs/ferryman": {
			"doc": {
				"identifier": "ferryman",
				"payload": {
					"label": "The Ferryman",
					"is_player_character": false,
					"data": {
						"rank": 3,
						"title": "",
						"faction": "Ls.global.factions.guild",
						"stats": [{"key": "strong", "value": {"score": 7}}],
					},
				},
			},
			"template": TEMPLATE,
		},
	})


func _value(expr: String) -> Variant:
	return _disp.eval_value(expr)


# ---------------------------------------------------------------------------
# Operators (§5.1)
# ---------------------------------------------------------------------------

func test_arithmetic_is_floating_point_by_precedence() -> void:
	assert_eq(_value("Var.g.trust + 2 * 3"), 9.0)
	assert_eq(_value("7 / 2"), 3.5)
	assert_eq(_value("-7 % 3"), -1.0, "% takes the sign of the dividend")
	assert_eq(_value("7.5 % 2"), 1.5)
	assert_eq(_value("-Var.g.trust - -1"), -2.0)
	assert_eq(_value("(1 - 2) - 3"), -4.0)
	assert_eq(_value("1 - (2 - 3)"), 2.0)

func test_plus_joins_strings_and_refuses_to_mix_types() -> void:
	assert_eq(_value("'Sir ' + Var.g.name"), "Sir Ada")
	assert_null(_value("'Level ' + Var.g.trust"))
	assert_null(_value("Var.g.met + 1"))
	assert_push_error_count(2)

func test_comparisons() -> void:
	assert_true(_disp.eval_condition("Var.g.trust + 2 >= 4"))
	assert_false(_disp.eval_condition("Var.g.trust < 3"))
	assert_true(_disp.eval_condition("Var.g.trust <= 3 && Var.g.trust > 2.5"))
	assert_true(_disp.eval_condition("Var.g.name == 'Ada' && Var.g.name != 'Bob'"))
	assert_true(_disp.eval_condition("Var.g.met == (Var.g.trust > 1)"))
	assert_false(_disp.eval_condition("Var.g.trust == '3'"), "types never convert")
	assert_false(_disp.eval_condition("Var.g.name < 'B'"))
	assert_push_error_count(2)

func test_an_int_variable_equals_a_float_literal() -> void:
	# GDScript stores 3 as an int; Tarinoi numbers are all one type.
	assert_true(_disp.eval_condition("Var.g.trust == 3"))

func test_division_and_remainder_by_zero_are_errors() -> void:
	assert_null(_value("1 / 0"))
	assert_null(_value("1 % 0"))
	assert_false(_disp.eval_condition("1 / 0 > 0"))
	assert_push_error_count(3)

func test_and_or_short_circuit() -> void:
	assert_false(_disp.eval_condition("false && Fn.g.check()"))
	assert_true(_disp.eval_condition("Var.g.met || Fn.g.check()"))
	assert_eq(_fn.calls, [])
	assert_true(_disp.eval_condition("Var.g.met && Fn.g.check()"))
	assert_eq(_fn.calls, ["check"])

func test_fallbacks() -> void:
	assert_eq(_value("'' || 'x'"), "x")
	assert_eq(_value("0 ?? 1"), 0.0)
	assert_eq(_value("null ?? 'x'"), "x")

func test_a_failing_fallback_operand_fails_outside_a_line() -> void:
	assert_null(_value("Var.g.missing_collection.x || 'x'"))
	assert_push_error_count(1)

func test_calls_take_operators_in_their_arguments() -> void:
	assert_true(_disp.eval_condition("Fn.g.half(Var.g.trust + 1) == 2"))

func test_unary_operators_check_their_operand() -> void:
	assert_false(_disp.eval_condition("!Var.g.trust"))
	assert_null(_value("-Var.g.name"))
	assert_push_error_count(2)


# ---------------------------------------------------------------------------
# Conditions fail closed
# ---------------------------------------------------------------------------

func test_a_condition_that_does_not_parse_is_false_and_reported_once() -> void:
	assert_false(_disp.eval_condition("Var.g.met &&"))
	assert_false(_disp.eval_condition("Var.g.met &&"))
	assert_push_error_count(1, "reported once, however often it is evaluated")

func test_a_condition_that_is_not_boolean_is_false() -> void:
	assert_false(_disp.eval_condition("Var.g.trust + 1"))
	assert_push_error_count(1)


# ---------------------------------------------------------------------------
# Side-effect detection (§5.4)
# ---------------------------------------------------------------------------

func test_only_a_whole_call_is_a_side_effect() -> void:
	assert_true(_disp.is_call_expression("Fn.g.bump()"))
	assert_true(_disp.is_call_expression(" Fn.g.half(Var.g.trust - 1) "))
	assert_false(_disp.is_call_expression("Hello {{ Fn.g.greeting() }}"))
	assert_false(_disp.is_call_expression("Fn.g.bump() is great"))
	assert_false(_disp.is_call_expression("Fn.g.bump() && true"))
	assert_false(_disp.is_call_expression("plain text"))


# ---------------------------------------------------------------------------
# Lines (§5.6)
# ---------------------------------------------------------------------------

func _line(text: String) -> String:
	return _disp.render_line(text)

func test_line_replaces_references_with_values() -> void:
	assert_eq(_line("Hello, {{ Var.p.name }}."), "Hello, Ada.")
	assert_eq(_line("Tier: {{Ls.global.tiers.top}}"), "Tier: gold")

func test_line_renders_numbers_booleans_and_unset() -> void:
	assert_eq(_line("{{ Var.p.level }}/{{ Var.p.gold }}/{{ Var.p.brave }}"), "7/0/true")
	assert_eq(_line("[{{ Var.p.nickname }}]"), "[]")
	assert_eq(_line("{{ 7 / 2 }} {{ 0.1 + 0.2 }} {{ 1 / 3 }}"), "3.5 0.30000000000000004 0.3333333333333333")

func test_line_fallbacks() -> void:
	assert_eq(_line("{{ Var.p.title || 'stranger' }}"), "stranger")
	assert_eq(_line("{{ Var.p.title ?? 'stranger' }}"), "")
	assert_eq(_line("{{ Var.p.gold || 'none' }}"), "none")
	assert_eq(_line("{{ Var.p.gold ?? 'none' }}"), "0")

func test_line_falls_back_past_what_it_cannot_resolve() -> void:
	assert_eq(_line("{{ Var.nope.x || Var.p.name }}"), "Ada")
	assert_eq(_line("{{ Fn.g.unknown() ?? 'friend' }}"), "friend")

func test_line_calls_pure_functions() -> void:
	assert_eq(_line("{{ Fn.g.greeting() }}, {{ Fn.g.shout('hey') }}"), "Well met, hey!")

func test_line_refuses_functions_that_are_not_pure() -> void:
	assert_eq(_line("[{{ Fn.g.bump() }}]"), "[]")
	assert_eq(_line("{{ Fn.g.bump() ?? 'refused' }}"), "refused")
	assert_eq(_fn.calls, [], "never called for display")
	assert_push_error_count(1, "the one with no fallback is reported")

func test_line_unresolved_renders_empty_and_is_reported_once() -> void:
	assert_eq(_line("a{{ Fn.g.unknown() }}b"), "ab")
	assert_eq(_line("a{{ Fn.g.unknown() }}b"), "ab")
	assert_push_error_count(1)

func test_line_syntax_error_shows_as_written() -> void:
	assert_eq(_line("x {{ Var.p.name || }} y"), "x {{ Var.p.name || }} y")
	assert_eq(_line("{{ Var.p. }}"), "{{ Var.p. }}")
	assert_push_error_count(2)

func test_line_escapes() -> void:
	assert_eq(_line("\\{{ not this }} but {{ Var.p.name }}"), "{{ not this }} but Ada")

func test_line_operators() -> void:
	assert_eq(_line("{{ Var.p.level * 2 }} gold, {{ 'Sir ' + Var.p.name }}"), "14 gold, Sir Ada")

func test_line_never_shows_a_card() -> void:
	assert_eq(_line("[{{ Card.CurrentContextCard }}]"), "[]")
	assert_push_error_count(1)

func test_worked_examples_from_the_spec() -> void:
	_p.values = {"name": "Ada"}
	assert_eq(_line("Hi {{ Var.p.name }}!"), "Hi Ada!")
	assert_eq(_line("{{ Var.p.gold }} gold"), "0 gold")
	assert_eq(_line("{{ Var.p.gold || 'no' }} gold"), "no gold")
	assert_eq(_line("{{ Var.p.gold ?? 'no' }} gold"), "0 gold")
	assert_eq(_line("{{ Fn.x.f() ?? 'a stranger' }}"), "a stranger")
	assert_eq(_line("{{ Fn.x.f() }}."), ".")
	assert_eq(_line("\\{{ not a value }}"), "{{ not a value }}")
	assert_eq(_line("{{ Var.p. }}"), "{{ Var.p. }}")
	assert_push_error_count(2, "the unresolved call and the syntax error")

func test_format_number() -> void:
	assert_eq(Dispatcher.format_number(7.0), "7")
	assert_eq(Dispatcher.format_number(-2.5), "-2.5")
	assert_eq(Dispatcher.format_number(0.5), "0.5")
	assert_eq(Dispatcher.format_number(-0.0), "0")
	assert_eq(Dispatcher.format_number(1234567.0), "1234567")
	assert_eq(Dispatcher.format_number(0.1 + 0.2), "0.30000000000000004")
	assert_eq(Dispatcher.format_number(10.0), "10")
	assert_eq(Dispatcher.format_number(100.0), "100")
	assert_eq(Dispatcher.format_number(0.001), "0.001")
	assert_eq(Dispatcher.format_number(-10.0), "-10")


# ---------------------------------------------------------------------------
# Entities and entity fields (§5.7)
# ---------------------------------------------------------------------------

func test_line_shows_an_entity_as_its_label() -> void:
	assert_eq(_line("{{ Ent.character.npcs.ferryman }}"), "The Ferryman")

func test_entity_fields_read_the_stored_document() -> void:
	assert_eq(_value("Ent.character.npcs.ferryman.payload.data.rank"), 3.0)
	assert_eq(_value("Ent.character.npcs.ferryman.payload.label"), "The Ferryman")
	assert_eq(_value("Ent.character.npcs.ferryman.identifier"), "ferryman")
	assert_eq(_value("Ent.character.npcs.ferryman.payload.is_player_character"), false)

func test_dictionary_entries_are_named_by_key() -> void:
	assert_eq(_value("Ent.character.npcs.ferryman.payload.data.stats.strong.score"), 7.0)
	assert_eq(_line("{{ Ent.character.npcs.ferryman.payload.data.stats.weak.score ?? 'n/a' }}"), "n/a")

func test_a_list_reference_field_reads_as_its_option_value() -> void:
	assert_eq(_value("Ent.character.npcs.ferryman.payload.data.faction"), "The Guild")

func test_unreachable_fields_are_unresolved() -> void:
	for path: String in ["payload.data.aliases", "payload.data.stats", "payload.data.mood",
			"payload.data.rank.x", "payload.data.nope", "payload.avatar_refs", "payload.data.brave"]:
		assert_eq(_line("{{ Ent.character.npcs.ferryman.%s ?? 'none' }}" % path), "none", path)

func test_an_unknown_entity_is_unresolved() -> void:
	assert_eq(_line("{{ Ent.character.npcs.nobody || 'nobody' }}"), "nobody")

func test_entity_fields_in_conditions_and_arguments() -> void:
	assert_true(_disp.eval_condition("Ent.character.npcs.ferryman.payload.data.rank + 2 >= 5"))
	assert_eq(_disp.eval_call("Fn.g.echo(Ent.character.npcs.ferryman.payload.data.rank)"), 3.0,
		"a function receives the field's value, not the reference")

func test_an_entity_argument_receives_the_entity() -> void:
	var v: Variant = _disp.eval_call("Fn.g.echo(Ent.character.npcs.ferryman)")
	assert_eq((v as Dictionary).get("label"), "The Ferryman")

func test_entity_field_type_table() -> void:
	var f := func(p: String) -> Dictionary: return TarinoiEntityFields.field_type(TEMPLATE, p.split("."))
	assert_eq(f.call("payload.data.rank"), {"data_type": "number", "list_ref": false})
	assert_eq(f.call("payload.data.faction"), {"data_type": "string", "list_ref": true})
	assert_eq(f.call("payload.label"), {"data_type": "string", "list_ref": false})
	assert_eq(f.call("payload.data.stats.anything.score")["data_type"], "number")
	assert_eq(f.call("payload.data.stats.strong.nope"), {"issue": "unknown field"})
	assert_eq(f.call("payload.data.aliases"), {"issue": "unsupported field"})
	assert_eq(f.call("payload.data.stats.strong"), {"issue": "unsupported field"})
	assert_eq(f.call("payload.data"), {"issue": "unknown field"})


# ---------------------------------------------------------------------------
# Cards
# ---------------------------------------------------------------------------

func test_card_arguments() -> void:
	var card := {"base_ref": "line"}
	_disp.set_context_card(card, "abc-123")
	assert_eq(_disp.eval_call("Fn.g.echo(Card.CurrentContextCard)"), card)
	assert_eq(_disp.eval_call("Fn.g.echo(Card.DwlD3-K_OeTgSg7UZ8X4I)"), "DwlD3-K_OeTgSg7UZ8X4I")
	assert_eq(_disp.get_context_card_id(), "abc-123")
