class_name Dispatcher

# Evaluates Tarinoi expressions against the game: conditions, output selectors,
# function-call fields, and the values in a line's {{ … }}. The evaluation rules
# are "Writing your own integration" §5.1 and §5.6:
#
# - Numbers are floating point; / and % by zero are errors; % takes the sign of
#   the dividend. + adds numbers or joins two strings. Nothing converts.
# - && and || short-circuit. a || b is a when a is truthy, else b; a ?? b is b
#   only when a is null. In a line both also fall back when a can't be resolved.
# - An error is an authoring error. It is reported once per expression, and the
#   dialogue carries on: a condition is false, a call is skipped, a line's value
#   renders empty.
#
# Function arguments: a bare Var.* reference passes as a VarRef, so the function
# can write through it; Card.CurrentContextCard passes the card being evaluated;
# Card.<document id> passes the id; anything else passes as its value.

var _registry: BindingRegistry
var _lists: Dictionary = {}          # "collection_name/list_identifier" → Array of option dicts
var _var_types: Dictionary = {}      # "collection.name" → declared data_type
var _fn_effects: Dictionary = {}     # "collection.name" → declared function_effect
var _entities: Dictionary = {}       # "template/group/identifier" → { "doc": { identifier, payload }, "template": payload }
var _cache: Dictionary = {}          # expression → ExpressionParser.parse() result
var _line_cache: Dictionary = {}     # line text → ExpressionParser.parse_line() result
var _reported: Dictionary = {}       # report key → true, so each problem is logged once
var _context_card: Dictionary = {}   # the card being evaluated — Card.CurrentContextCard
var _context_card_id: String = ""


## The failure of an evaluation, carried up the tree in place of a value.
class EvalError:
	var message: String

	func _init(msg: String) -> void:
		message = msg


func _init(registry: BindingRegistry) -> void:
	_registry = registry


## Replace the in-memory list data.  Called by TarinoiRuntime after every
## configure() and sync so that Ls.* expressions always see current data.
func set_lists(lists: Dictionary) -> void:
	_lists = lists


## Declared variable types, "collection.name" → data_type, so that an unset
## variable reads as "", 0 or false in operators and lines.
func set_variable_types(types: Dictionary) -> void:
	_var_types = types


## Declared function effects, "collection.name" → function_effect. A line calls
## only functions declared pure.
func set_function_effects(effects: Dictionary) -> void:
	_fn_effects = effects


## Entities for Ent.* references, keyed "template/group/identifier", each
## { "doc": { "identifier", "payload" }, "template": template payload }.
func set_entities(entities: Dictionary) -> void:
	_entities = entities


## Set the card being evaluated: what Card.CurrentContextCard resolves to.
func set_context_card(card: Dictionary, card_id: String = "") -> void:
	_context_card = card
	_context_card_id = card_id


## The document id of the card being evaluated, or "" outside an evaluation.
func get_context_card_id() -> String:
	return _context_card_id


# ---------------------------------------------------------------------------
# Public API
# ---------------------------------------------------------------------------

## Evaluates a condition. Empty → true. A condition that fails to parse or to
## evaluate, or that is not true or false, is reported once and is false.
func eval_condition(expr: String) -> bool:
	if expr.strip_edges().is_empty():
		return true
	var ast: Variant = _ast(expr)
	if ast == null:
		return false
	var v: Variant = _eval(ast, false)
	if v is EvalError:
		_report(expr, "condition '%s' failed: %s — treated as false" % [expr, (v as EvalError).message])
		return false
	if not v is bool:
		_report(expr, "condition '%s' is %s, not true or false — treated as false" % [expr, _describe(v)])
		return false
	return v


## Evaluates a function-call field or an output selector: a single call.
## Returns the call's result, or null when it can't be made (reported once).
func eval_call(expr: String) -> Variant:
	var ast: Variant = _ast(expr)
	if ast == null:
		return null
	if not ExpressionParser.is_call(ast):
		_report(expr, "'%s' is not a single function call — skipped" % expr)
		return null
	var v: Variant = _eval(ast, false)
	if v is EvalError:
		_report(expr, "call '%s' failed: %s" % [expr, (v as EvalError).message])
		return null
	return v


## Evaluates an output selector (§5.5). A single call gives the call's result;
## any other expression is a condition, so true or false. Returns null when it
## can't be evaluated, or when a condition isn't true or false (reported once).
func eval_selector(expr: String) -> Variant:
	var ast: Variant = _ast(expr)
	if ast == null:
		return null
	if ExpressionParser.is_call(ast):
		return eval_call(expr)
	var v: Variant = _eval(ast, false)
	if v is EvalError:
		_report(expr, "output selector '%s' failed: %s" % [expr, (v as EvalError).message])
		return null
	if not v is bool:
		_report(expr, "output selector '%s' is %s, not true or false" % [expr, _describe(v)])
		return null
	return v


## Evaluates any expression and returns its value; null when it fails.
func eval_value(expr: String) -> Variant:
	if expr.strip_edges().is_empty():
		return null
	var ast: Variant = _ast(expr)
	if ast == null:
		return null
	var v: Variant = _eval(ast, false)
	if v is EvalError:
		_report(expr, "expression '%s' failed: %s" % [expr, (v as EvalError).message])
		return null
	return v


## True if the expression is a single call to a bound, callable function.
func has_call(expr: String) -> bool:
	var ast: Variant = _ast(expr)
	if not ExpressionParser.is_call(ast):
		return false
	var impl: Object = _registry.get_fn_impl(ast["collection"])
	return impl != null and impl.has_method(ast["name"])


## True unless the expression calls a function that isn't bound: whether an
## output selector can route at all. Text that doesn't parse counts as bound,
## so that evaluating it reports the error.
func selector_bound(expr: String) -> bool:
	var parsed: Dictionary = _parse_cached(expr)
	if not (parsed["error"] as String).is_empty():
		return true
	return _calls_bound(parsed["ast"])


func _calls_bound(node: Variant) -> bool:
	if not node is Dictionary:
		return true
	match node["type"]:
		"call":
			var impl: Object = _registry.get_fn_impl(node["collection"])
			if impl == null or not impl.has_method(node["name"]):
				return false
			for arg: Variant in node["args"]:
				if not _calls_bound(arg):
					return false
		"unary":
			return _calls_bound(node["operand"])
		"binary":
			return _calls_bound(node["left"]) and _calls_bound(node["right"])
	return true


## True if the whole string is one Fn.* call: what makes a card.data value a
## side effect (§5.4). Never reports; a line that merely mentions Fn. is text.
func is_call_expression(expr: String) -> bool:
	if not expr.strip_edges().begins_with("Fn."):
		return false
	var parsed: Dictionary = _parse_cached(expr)
	return parsed["error"].is_empty() and ExpressionParser.is_call(parsed["ast"])


## Renders a line's {{ … }} values (§5.6). An interpolation with a syntax error
## shows as written; one that resolves to nothing renders empty. Each problem is
## reported once.
func render_line(text: String) -> String:
	if not "{{" in text:
		return text
	if not _line_cache.has(text):
		_line_cache[text] = ExpressionParser.parse_line(text)
	var out := ""
	for seg: Dictionary in _line_cache[text]:
		if seg["type"] == "text":
			out += seg["value"]
			continue
		if not (seg["error"] as String).is_empty():
			_report("line:" + seg["source"], "line value %s: %s — shown as written" % [seg["source"], seg["error"]])
			out += seg["source"]
			continue
		var v: Variant = _eval(seg["ast"], true)
		if v is EvalError:
			_report("line:" + seg["source"], "line value %s did not resolve: %s" % [seg["source"], (v as EvalError).message])
			continue
		out += to_text(v)
	return out


## How a value renders in a line: strings as they are, numbers in their shortest
## round-trip invariant form (7, 0.5), booleans as true/false, anything else empty.
static func to_text(v: Variant) -> String:
	v = VarRef.resolve(v)
	if v is String or v is StringName:
		return String(v)
	if v is bool:
		return "true" if v else "false"
	if v is int:
		return str(v)
	if v is float:
		return format_number(v)
	return ""


## The shortest decimal that reads back as the same float, with "." for the
## point and no ".0" on whole numbers.
static func format_number(n: float) -> String:
	if is_nan(n):
		return "NaN"
	if is_inf(n):
		return "Infinity" if n > 0 else "-Infinity"
	if n == 0.0:
		return "0"
	for places in range(0, 18):
		var s := String.num(n, places)
		if s.to_float() == n:
			return s
	return str(n)


# ---------------------------------------------------------------------------
# Parsing and reporting
# ---------------------------------------------------------------------------

func _parse_cached(expr: String) -> Dictionary:
	if not _cache.has(expr):
		_cache[expr] = ExpressionParser.parse(expr)
	return _cache[expr]


## The AST of an expression, or null after reporting its syntax error once.
func _ast(expr: String) -> Variant:
	var parsed := _parse_cached(expr)
	if not (parsed["error"] as String).is_empty():
		_report(expr, "can't parse '%s': %s" % [expr, parsed["error"]])
		return null
	return parsed["ast"]


func _report(key: String, message: String) -> void:
	if _reported.has(key):
		return
	_reported[key] = true
	TarinoiLogger.error("Dispatcher: " + message)


# ---------------------------------------------------------------------------
# Evaluation
# ---------------------------------------------------------------------------

## Truthiness for the || fallback: "", 0, false and null are falsy.
static func _truthy(value: Variant) -> bool:
	var resolved: Variant = VarRef.resolve(value)
	if resolved == null:
		return false
	if resolved is bool:
		return resolved
	if resolved is int or resolved is float:
		return resolved != 0
	if resolved is String or resolved is StringName:
		return not String(resolved).is_empty()
	return true


func _eval(node: Variant, line: bool) -> Variant:
	if not node is Dictionary:
		return EvalError.new("malformed expression")
	match node["type"]:
		"literal":
			return node["value"]
		"ref":
			return _read_ref(node, line)
		"call":
			return _call(node, line)
		"unary":
			return _unary(node, line)
		"binary":
			return _binary(node, line)
	return EvalError.new("unknown expression node '%s'" % node["type"])


func _unary(node: Dictionary, line: bool) -> Variant:
	var v: Variant = _eval(node["operand"], line)
	if v is EvalError:
		return v
	if node["op"] == "!":
		return not v if v is bool else _type_error("!", "a boolean", v)
	return -float(v) if _is_number(v) else _type_error("-", "a number", v)


func _binary(node: Dictionary, line: bool) -> Variant:
	var op: String = node["op"]
	if op == "||" or op == "??":
		var left: Variant = _eval(node["left"], line)
		if left is EvalError:
			return _eval(node["right"], line) if line else left
		var use_right: bool = left == null if op == "??" else not _truthy(left)
		return _eval(node["right"], line) if use_right else left
	if op == "&&":
		var left: Variant = _eval(node["left"], line)
		if left is EvalError:
			return left
		if not left is bool:
			return _type_error(op, "a boolean", left)
		if not left:
			return false
		var right: Variant = _eval(node["right"], line)
		if right is EvalError:
			return right
		return right if right is bool else _type_error(op, "a boolean", right)
	var a: Variant = _eval(node["left"], line)
	if a is EvalError:
		return a
	var b: Variant = _eval(node["right"], line)
	if b is EvalError:
		return b
	match op:
		"==", "!=":
			if _type_of(a) != _type_of(b):
				return EvalError.new("%s needs two values of the same type, not %s and %s" % [op, _type_of(a), _type_of(b)])
			var same: bool = (float(a) == float(b)) if _is_number(a) else a == b
			return same if op == "==" else not same
		"+":
			if _is_string(a) or _is_string(b):
				if _type_of(a) != _type_of(b):
					return EvalError.new("+ needs two values of the same type, not %s and %s" % [_type_of(a), _type_of(b)])
				return String(a) + String(b)
	if not _is_number(a):
		return _type_error(op, "a number", a)
	if not _is_number(b):
		return _type_error(op, "a number", b)
	var x := float(a)
	var y := float(b)
	match op:
		"+": return x + y
		"-": return x - y
		"*": return x * y
		"/", "%":
			if y == 0.0:
				return EvalError.new("division by zero: %s" % op)
			return x / y if op == "/" else fmod(x, y)
		"<": return x < y
		"<=": return x <= y
		">": return x > y
		">=": return x >= y
	return EvalError.new("unsupported operator %s" % op)


## The value of a reference used as a value: an operand, a line's value, or a
## non-variable argument.
func _read_ref(node: Dictionary, line: bool) -> Variant:
	var seg: PackedStringArray = node["segments"]
	var path: String = node["path"]
	match seg[0]:
		"Var":
			var ref: Variant = _var_ref(node)
			if ref is EvalError:
				return ref
			var v: Variant = (ref as VarRef).get_value()
			if v == null:
				v = _unset_value(_var_types.get(seg[1] + "." + seg[2], ""))
			return _norm(v)
		"Ls":
			if seg.size() != 4:
				return EvalError.new("malformed list reference %s" % path)
			return _resolve_list(seg[1], seg[2], seg[3])
		"Ent":
			if seg.size() < TarinoiEntityFields.ENTITY_SEGMENTS:
				return EvalError.new("malformed entity reference %s" % path)
			if seg.size() > TarinoiEntityFields.ENTITY_SEGMENTS:
				return _entity_field(seg, path)
			if line:
				var entry: Variant = _entity(seg, path)
				return entry if entry is EvalError else _norm(((entry as Dictionary)["doc"]["payload"] as Dictionary).get("label"))
			return _entity_value(seg, path)
		"Card":
			if line:
				return EvalError.new("a card is not a value to show: %s" % path)
			return _card(seg)
	return EvalError.new("unknown reference %s" % path)


func _var_ref(node: Dictionary) -> Variant:
	var seg: PackedStringArray = node["segments"]
	if seg.size() != 3:
		return EvalError.new("malformed variable reference %s" % node["path"])
	var impl: Object = _registry.get_var_impl(seg[1])
	if impl == null:
		return EvalError.new("unbound variable collection '%s'" % seg[1])
	return VarRef.new(impl, seg[1], seg[2])


func _card(seg: PackedStringArray) -> Variant:
	if seg[1] == "CurrentContextCard":
		return _context_card
	if seg[1].is_empty():
		return EvalError.new("malformed card reference")
	return seg[1]


func _call(node: Dictionary, line: bool) -> Variant:
	var collection: String = node["collection"]
	var fn_name: String = node["name"]
	var impl: Object = _registry.get_fn_impl(collection)
	if impl == null:
		return EvalError.new("unbound function collection '%s'" % collection)
	if not impl.has_method(fn_name):
		return EvalError.new("function not found %s" % node["path"])
	if line and _fn_effects.get(collection + "." + fn_name, "") != "pure":
		return EvalError.new("%s is not declared pure, so a line doesn't call it" % node["path"])
	var args: Array = []
	for arg: Variant in node["args"]:
		var v: Variant
		var seg: PackedStringArray = arg["segments"] if arg is Dictionary and arg["type"] == "ref" else PackedStringArray()
		if seg.is_empty():
			v = _eval(arg, line)
		elif seg[0] == "Var":
			v = _var_ref(arg)
		elif seg[0] == "Card":
			v = _card(seg)
		elif seg[0] == "Ent" and seg.size() == TarinoiEntityFields.ENTITY_SEGMENTS:
			v = _entity_value(seg, arg["path"])
		else:
			v = _eval(arg, line)
		if v is EvalError:
			return v
		args.append(v)
	TarinoiLogger.debug("→ %s(%s)" % [node["path"], ", ".join(args.map(func(a: Variant) -> String: return str(a)))])
	var result: Variant = impl.callv(fn_name, args)
	TarinoiLogger.debug("  ← %s" % str(result))
	return _norm(result)


func _resolve_list(collection_name: String, list_name: String, key: String) -> Variant:
	var list_key := collection_name + "/" + list_name
	if not _lists.has(list_key):
		return EvalError.new("list not found Ls.%s.%s" % [collection_name, list_name])
	for opt: Variant in (_lists[list_key] as Array):
		if opt is Dictionary and (opt as Dictionary).get("key", "") == key:
			var d := opt as Dictionary
			return _norm(d.get("option_value", d.get("value", null)))
	return EvalError.new("list option not found Ls.%s.%s.%s" % [collection_name, list_name, key])


func _entity(seg: PackedStringArray, path: String) -> Variant:
	var key := "%s/%s/%s" % [seg[1], seg[2], seg[3]]
	if not _entities.has(key):
		return EvalError.new("no entity %s" % path)
	return _entities[key]


## An entity as an argument value: the game's bound entity collection if it has
## one for the group, otherwise the synced entity payload.
func _entity_value(seg: PackedStringArray, path: String) -> Variant:
	var impl: Object = _registry.get_ent_impl(seg[2])
	if impl != null and impl.has_method("get_entity"):
		return impl.get_entity(seg[3])
	var entry: Variant = _entity(seg, path)
	return entry if entry is EvalError else (entry as Dictionary)["doc"]["payload"]


func _entity_field(seg: PackedStringArray, path: String) -> Variant:
	var entry: Variant = _entity(seg, path)
	if entry is EvalError:
		return entry
	var field := seg.slice(TarinoiEntityFields.ENTITY_SEGMENTS)
	var ftype := TarinoiEntityFields.field_type((entry as Dictionary).get("template", {}), field)
	if ftype.has("issue"):
		return EvalError.new("%s: %s" % [path, ftype["issue"]])
	var read := TarinoiEntityFields.read((entry as Dictionary)["doc"], field)
	if read.has("error"):
		return EvalError.new("%s: %s" % [path, read["error"]])
	var v: Variant = read["value"]
	if v == null or (ftype["list_ref"] and v is String and (v as String).is_empty()):
		return null
	if not ftype["list_ref"]:
		return _norm(v)
	var ls := str(v).split(".")
	if ls.size() != 4 or ls[0] != "Ls":
		return EvalError.new("%s holds '%s', not a list reference" % [path, str(v)])
	return _resolve_list(ls[1], ls[2], ls[3])


# ---------------------------------------------------------------------------
# Values
# ---------------------------------------------------------------------------

static func _unset_value(data_type: String) -> Variant:
	match data_type:
		"string": return ""
		"number": return 0.0
		"boolean": return false
	return null


## Numbers are floats; a VarRef returned by a function reads as its value.
static func _norm(v: Variant) -> Variant:
	v = VarRef.resolve(v)
	if v is int:
		return float(v)
	if v is StringName:
		return String(v)
	return v


static func _is_number(v: Variant) -> bool:
	return v is float or v is int


static func _is_string(v: Variant) -> bool:
	return v is String or v is StringName


static func _type_of(v: Variant) -> String:
	if v == null:
		return "unset"
	if v is bool:
		return "boolean"
	if _is_number(v):
		return "number"
	if _is_string(v):
		return "string"
	return "object"


static func _type_error(op: String, expected: String, v: Variant) -> EvalError:
	return EvalError.new("%s needs %s, not %s" % [op, expected, _type_of(v)])


static func _describe(v: Variant) -> String:
	return "%s (%s)" % [str(v), _type_of(v)]
