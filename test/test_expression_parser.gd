extends GutTest

# The expression grammar ("Writing your own integration" §5.1) and the line
# segmentation of §5.6. Cases follow parseInterpolation.spec.js in the Tarinoi
# app where they overlap.


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

func _ast(expr: String) -> Variant:
	var parsed := ExpressionParser.parse(expr)
	assert_eq(parsed["error"], "", "'%s' should parse" % expr)
	return parsed["ast"]

func _error(expr: String) -> String:
	var parsed := ExpressionParser.parse(expr)
	assert_null(parsed["ast"], "'%s' should not parse" % expr)
	return parsed["error"]

func _lit(v: Variant) -> Dictionary:
	return {"type": "literal", "value": v}

func _ref(path: String) -> Dictionary:
	var segments := path.split(".")
	if path.begins_with("Card."):
		segments = PackedStringArray(["Card", path.substr(5)])
	return {"type": "ref", "path": path, "segments": segments}

func _call(path: String, args: Array = []) -> Dictionary:
	var s := path.split(".")
	return {"type": "call", "path": path, "collection": s[1], "name": s[2], "args": args}

func _bin(op: String, left: Variant, right: Variant) -> Dictionary:
	return {"type": "binary", "op": op, "left": left, "right": right}

func _un(op: String, operand: Variant) -> Dictionary:
	return {"type": "unary", "op": op, "operand": operand}


# ---------------------------------------------------------------------------
# Literals
# ---------------------------------------------------------------------------

func test_empty_is_an_error() -> void:
	assert_eq(_error(""), "empty expression")
	assert_eq(_error("   "), "empty expression")

func test_keywords() -> void:
	assert_eq(_ast("true"), _lit(true))
	assert_eq(_ast("false"), _lit(false))
	assert_eq(_ast("null"), _lit(null))

func test_numbers_are_floats() -> void:
	assert_eq(_ast("3"), _lit(3.0))
	assert_true(_ast("3")["value"] is float)
	assert_eq(_ast("1.5"), _lit(1.5))

func test_minus_before_a_number_is_part_of_it() -> void:
	assert_eq(_ast("-1"), _lit(-1.0))
	assert_eq(_ast("- 1"), _un("-", _lit(1.0)), "with a space it is a negation")

func test_strings_in_either_quote_with_escapes() -> void:
	assert_eq(_ast('"hello"'), _lit("hello"))
	assert_eq(_ast("'hello'"), _lit("hello"))
	assert_eq(_ast("'it\\'s'"), _lit("it's"))
	assert_eq(_ast('"a\\nb"'), _lit("a\nb"))
	assert_eq(_ast("'a || b, c'"), _lit("a || b, c"), "operators inside quotes are text")

func test_unterminated_string_is_an_error() -> void:
	assert_eq(_error("'abc"), "unterminated string")


# ---------------------------------------------------------------------------
# References and calls
# ---------------------------------------------------------------------------

func test_references_of_any_length() -> void:
	assert_eq(_ast("Var.player.name"), _ref("Var.player.name"))
	assert_eq(_ast("Ls.global.tiers.top"), _ref("Ls.global.tiers.top"))
	assert_eq(_ast("Ent.character.npcs.ferryman.payload.data.stats.strong.score"),
		_ref("Ent.character.npcs.ferryman.payload.data.stats.strong.score"))

func test_card_reference_keeps_dashes_in_the_id() -> void:
	assert_eq(_ast("Card.DwlD3-K_OeTgSg7UZ8X4I"), _ref("Card.DwlD3-K_OeTgSg7UZ8X4I"))
	assert_eq(_ast("Card.CurrentContextCard"), _ref("Card.CurrentContextCard"))

func test_incomplete_references_are_errors() -> void:
	assert_string_contains(_error("Var.p."), "incomplete reference")
	assert_string_contains(_error("Ent.boss.$name.x"), "incomplete reference")

func test_call_with_no_arguments() -> void:
	assert_eq(_ast("Fn.global.HasKeycard()"), _call("Fn.global.HasKeycard"))

func test_call_arguments_are_expressions() -> void:
	assert_eq(_ast("Fn.a.f(Var.c.d + 1, 'x', Fn.a.g(true))"), _call("Fn.a.f", [
		_bin("+", _ref("Var.c.d"), _lit(1.0)),
		_lit("x"),
		_call("Fn.a.g", [_lit(true)]),
	]))

func test_card_arguments() -> void:
	assert_eq(_ast("Fn.tarinoi.CardVisitCount(Card.DwlD3-K_OeTgSg7UZ8X4I)"),
		_call("Fn.tarinoi.CardVisitCount", [_ref("Card.DwlD3-K_OeTgSg7UZ8X4I")]))

func test_only_fn_references_can_be_called() -> void:
	assert_string_contains(_error("Var.a.b()"), "not a function")

func test_unclosed_call_is_an_error() -> void:
	assert_string_contains(_error("Fn.a.f(1"), "unclosed call")
	assert_string_contains(_error("Fn.a.f(1 2)"), "unexpected")

func test_is_call() -> void:
	assert_true(ExpressionParser.is_call(_ast("Fn.a.f(1)")))
	assert_false(ExpressionParser.is_call(_ast("Fn.a.f(1) && true")))
	assert_false(ExpressionParser.is_call(_ast("Var.a.b")))
	assert_false(ExpressionParser.is_call(null))


# ---------------------------------------------------------------------------
# Operators and precedence
# ---------------------------------------------------------------------------

func test_multiplication_binds_tighter_than_addition() -> void:
	assert_eq(_ast("1 + 2 * 3"), _bin("+", _lit(1.0), _bin("*", _lit(2.0), _lit(3.0))))

func test_operators_are_left_associative() -> void:
	assert_eq(_ast("1 - 2 - 3"), _bin("-", _bin("-", _lit(1.0), _lit(2.0)), _lit(3.0)))
	assert_eq(_ast("a.b ?? c.d || e.f"), _bin("||", _bin("??", _ref("a.b"), _ref("c.d")), _ref("e.f")))

func test_and_binds_tighter_than_or() -> void:
	assert_eq(_ast("true || false && true"), _bin("||", _lit(true), _bin("&&", _lit(false), _lit(true))))

func test_comparison_then_equality_then_and() -> void:
	assert_eq(_ast("Var.g.t + 2 >= 4 == true && x.y"),
		_bin("&&", _bin("==", _bin(">=", _bin("+", _ref("Var.g.t"), _lit(2.0)), _lit(4.0)), _lit(true)), _ref("x.y")))

func test_two_character_operators_are_read_whole() -> void:
	assert_eq(_ast("1 <= 2")["op"], "<=")
	assert_eq(_ast("1 != 2")["op"], "!=")
	assert_eq(_ast("1 >= 2")["op"], ">=")

func test_unary_binds_tighter_than_any_binary_operator() -> void:
	assert_eq(_ast("!a.b && c.d"), _bin("&&", _un("!", _ref("a.b")), _ref("c.d")))
	assert_eq(_ast("-Var.g.t - -1"), _bin("-", _un("-", _ref("Var.g.t")), _lit(-1.0)))
	assert_eq(_ast("!!true"), _un("!", _un("!", _lit(true))))

func test_parentheses_group() -> void:
	assert_eq(_ast("(true || false) && true"), _bin("&&", _bin("||", _lit(true), _lit(false)), _lit(true)))
	assert_eq(_ast("1 - (2 - 3)"), _bin("-", _lit(1.0), _bin("-", _lit(2.0), _lit(3.0))))

func test_negated_group_inside_a_group_keeps_its_negation() -> void:
	# The app once lost this negation when reading conditions back.
	assert_eq(_ast("a.b && !(c.d || e.f)"),
		_bin("&&", _ref("a.b"), _un("!", _bin("||", _ref("c.d"), _ref("e.f")))))

func test_spacing_does_not_matter() -> void:
	assert_eq(_ast("Fn.a.f(1,2)&&!x.y"), _ast(" Fn.a.f( 1 , 2 )  &&  ! x.y "))

func test_syntax_errors() -> void:
	assert_string_contains(_error("true true"), "unexpected")
	assert_string_contains(_error("(true"), "unclosed '('")
	assert_string_contains(_error("1 +"), "expected a value")
	assert_string_contains(_error("a.b # c"), "unexpected character")


# ---------------------------------------------------------------------------
# Lines (§5.6)
# ---------------------------------------------------------------------------

func test_a_line_without_braces_is_one_text_segment() -> void:
	assert_eq(ExpressionParser.parse_line("Hello."), [{"type": "text", "value": "Hello."}])
	assert_false(ExpressionParser.has_interpolation("Hello."))

func test_a_line_splits_into_text_and_values() -> void:
	var segs := ExpressionParser.parse_line("Hi {{ Var.p.name }}!")
	assert_eq(segs.size(), 3)
	assert_eq(segs[0], {"type": "text", "value": "Hi "})
	assert_eq(segs[1]["source"], "{{ Var.p.name }}")
	assert_eq(segs[1]["ast"], _ref("Var.p.name"))
	assert_eq(segs[2], {"type": "text", "value": "!"})
	assert_true(ExpressionParser.has_interpolation("Hi {{ Var.p.name }}!"))

func test_escaped_braces_are_text() -> void:
	assert_eq(ExpressionParser.parse_line("\\{{ not a value }}"), [{"type": "text", "value": "{{ not a value }}"}])
	assert_false(ExpressionParser.has_interpolation("\\{{ x }}"))

func test_the_first_closing_braces_close_even_inside_a_string() -> void:
	var segs := ExpressionParser.parse_line("{{ 'a}}b' }}")
	assert_eq(segs[0]["source"], "{{ 'a}}")
	assert_eq(segs[0]["error"], "unterminated string")

func test_an_unclosed_interpolation_is_an_error() -> void:
	var segs := ExpressionParser.parse_line("a {{ Var.p.x and {{ Var.p.y }}")
	assert_eq(segs[1]["source"], "{{ Var.p.x and ")
	assert_eq(segs[1]["error"], "unclosed {{")
	assert_eq(segs[2]["ast"], _ref("Var.p.y"), "the later one still parses")

func test_a_syntax_error_inside_braces_is_kept_with_its_source() -> void:
	var segs := ExpressionParser.parse_line("{{ Var.p. }}")
	assert_eq(segs[0]["source"], "{{ Var.p. }}")
	assert_string_contains(segs[0]["error"], "incomplete reference")
