class_name ExpressionParser

# Parses Tarinoi expression strings into AST Dictionaries: conditions, output
# selectors, function-call fields, and the values inside a line's {{ … }}. One
# grammar serves them all; see "Writing your own integration" §5.1:
#
#   expression := unary ( binary-operator unary )*     by PRECEDENCE, left-associative
#   unary      := ( "!" | "-" ) unary | primary
#   primary    := literal | reference | reference "(" [ expression ( "," expression )* ] ")"
#               | "(" expression ")"
#   reference  := segment ( "." segment )*             segment: [A-Za-z0-9_$]+
#               | "Card." document-id                  document-id may contain "-"
#   literal    := "text" | 'text' | number | true | false | null    (-1 is a number)
#
# AST node shapes:
#   { "type": "literal", "value": bool | float | String | null }
#   { "type": "ref",     "path": "Var.group.name", "segments": PackedStringArray }
#   { "type": "call",    "path": "Fn.group.name", "collection": String, "name": String, "args": Array }
#   { "type": "unary",   "op": "!" | "-", "operand": node }
#   { "type": "binary",  "op": String, "left": node, "right": node }
#
# The parser never logs: it returns the first error as text and lets the caller
# decide how, and how often, to report it.

## Binding strength of the binary operators; higher binds tighter.
const PRECEDENCE := {
	"??": 1, "||": 1,
	"&&": 2,
	"==": 3, "!=": 3,
	"<": 4, "<=": 4, ">": 4, ">=": 4,
	"+": 5, "-": 5,
	"*": 6, "/": 6, "%": 6,
}

## Operator tokens, longest first so "<=" is never read as "<" then "=".
const _OPERATORS := ["??", "||", "&&", "==", "!=", "<=", ">=", "<", ">", "+", "-", "*", "/", "%"]

const _KEYWORDS := {"true": true, "false": false, "null": null}


## Parses an expression. Returns { "ast": node or null, "error": String };
## "error" is empty on success. An empty expression is an error here; callers
## that treat an empty condition as unconditional check for it first.
static func parse(expr: String) -> Dictionary:
	var p := _Parser.new()
	p.tokenize(expr)
	if p.error.is_empty() and p.toks.is_empty():
		p.error = "empty expression"
	var ast: Variant = null
	if p.error.is_empty():
		ast = p.expression(1)
	if p.error.is_empty() and not p.at_end():
		p.fail("unexpected '%s'" % p.peek_raw())
	if not p.error.is_empty():
		return {"ast": null, "error": p.error}
	return {"ast": ast, "error": ""}


## True when the node is a single call: what a function-call field or an output
## selector must be.
static func is_call(ast: Variant) -> bool:
	return ast is Dictionary and (ast as Dictionary).get("type", "") == "call"


# ---------------------------------------------------------------------------
# Line interpolation
# ---------------------------------------------------------------------------

## Splits a line into text and {{ … }} segments (§5.6). Text segments are
## { "type": "text", "value": String } with \{{ escapes resolved; interpolations
## are { "type": "interpolation", "source": String (as written, braces
## included), "ast": node or null, "error": String }.
static func parse_line(text: String) -> Array:
	var segments: Array = []
	var buf := ""
	var i := 0
	var n := text.length()
	while i < n:
		if text.substr(i, 3) == "\\{{":
			buf += "{{"
			i += 3
			continue
		if text.substr(i, 2) != "{{":
			buf += text[i]
			i += 1
			continue
		if not buf.is_empty():
			segments.append({"type": "text", "value": buf})
			buf = ""
		var inner_from := i + 2
		var close := text.find("}}", inner_from)
		var reopen := _next_opening(text, inner_from)
		var closed := close != -1 and (reopen == -1 or close < reopen)
		var inner_to: int = close if closed else (n if reopen == -1 else reopen)
		var to: int = close + 2 if closed else inner_to
		var seg := {"type": "interpolation", "source": text.substr(i, to - i), "ast": null, "error": ""}
		if not closed:
			seg["error"] = "unclosed {{"
		else:
			var parsed := parse(text.substr(inner_from, inner_to - inner_from))
			seg["ast"] = parsed["ast"]
			seg["error"] = parsed["error"]
		segments.append(seg)
		i = to
	if not buf.is_empty():
		segments.append({"type": "text", "value": buf})
	return segments


## Whether a line has any interpolation, escaped ones aside.
static func has_interpolation(text: String) -> bool:
	if not "{{" in text:
		return false
	for seg: Dictionary in parse_line(text):
		if seg["type"] == "interpolation":
			return true
	return false


static func _next_opening(text: String, from: int) -> int:
	var at := text.find("{{", from)
	while at > 0 and text[at - 1] == "\\":
		at = text.find("{{", at + 1)
	return at


# ---------------------------------------------------------------------------
# Inner parser — one instance per parse; holds the cursor and the first error.
# ---------------------------------------------------------------------------

class _Parser:
	# Each token: { "t": kind, "v": value, "raw": String }
	# kind: "path" | "num" | "str" | "op" | "not" | "(" | ")" | ","
	var toks: Array = []
	var pos: int = 0
	var error: String = ""

	func fail(message: String) -> void:
		if error.is_empty():
			error = message

	func at_end() -> bool:
		return pos >= toks.size()

	func peek_t() -> String:
		return "EOF" if at_end() else toks[pos]["t"]

	func peek_raw() -> String:
		return "end of expression" if at_end() else str(toks[pos]["raw"])

	func expression(min_prec: int) -> Variant:
		var left: Variant = unary()
		while error.is_empty() and peek_t() == "op":
			var op: String = toks[pos]["v"]
			var prec: int = ExpressionParser.PRECEDENCE[op]
			if prec < min_prec:
				break
			pos += 1
			var right: Variant = expression(prec + 1)
			left = {"type": "binary", "op": op, "left": left, "right": right}
		return left

	func unary() -> Variant:
		var t := peek_t()
		if t == "not" or (t == "op" and toks[pos]["v"] == "-"):
			var tok: Dictionary = toks[pos]
			pos += 1
			if t == "op" and peek_t() == "num" and toks[pos]["from"] == tok["to"]:
				# -1 is a number, not the negation of one.
				var num: float = toks[pos]["v"]
				pos += 1
				return {"type": "literal", "value": -num}
			return {"type": "unary", "op": "!" if t == "not" else "-", "operand": unary()}
		return primary()

	func primary() -> Variant:
		if at_end():
			fail("expected a value, got end of expression")
			return null
		var tok: Dictionary = toks[pos]
		match tok["t"]:
			"(":
				pos += 1
				var inner: Variant = expression(1)
				if peek_t() == ")":
					pos += 1
				else:
					fail("unclosed '('")
				return inner
			"str":
				pos += 1
				if not tok.get("terminated", true):
					fail("unterminated string")
				return {"type": "literal", "value": tok["v"]}
			"num":
				pos += 1
				return {"type": "literal", "value": tok["v"]}
			"path":
				pos += 1
				return path(tok)
		fail("expected a value, got '%s'" % tok["raw"])
		return null

	func path(tok: Dictionary) -> Variant:
		var segments: PackedStringArray = tok["v"]
		if segments.size() == 1 and ExpressionParser._KEYWORDS.has(segments[0]):
			return {"type": "literal", "value": ExpressionParser._KEYWORDS[segments[0]]}
		for s: String in segments:
			if s.is_empty() or s.begins_with("$"):
				fail("incomplete reference '%s'" % tok["raw"])
				return null
		if peek_t() != "(":
			return {"type": "ref", "path": tok["raw"], "segments": segments}
		pos += 1  # (
		var args: Array = []
		if peek_t() == ")":
			pos += 1
		else:
			while error.is_empty():
				args.append(expression(1))
				if peek_t() == ",":
					pos += 1
					continue
				if peek_t() == ")":
					pos += 1
					break
				fail("unclosed call to %s" % tok["raw"] if at_end() else "unexpected '%s' in call to %s" % [peek_raw(), tok["raw"]])
		if segments.size() != 3 or segments[0] != "Fn":
			fail("%s is not a function" % tok["raw"])
			return null
		return {"type": "call", "path": tok["raw"], "collection": segments[1], "name": segments[2], "args": args}

	func tokenize(expr: String) -> void:
		toks = []
		var i := 0
		var n := expr.length()
		while i < n and error.is_empty():
			var c := expr[i]
			if c in [" ", "\t", "\n", "\r"]:
				i += 1
				continue
			if c in ["(", ")", ","]:
				toks.append({"t": c, "v": c, "raw": c, "from": i, "to": i + 1})
				i += 1
				continue
			var op := _operator_at(expr, i)
			if not op.is_empty():
				toks.append({"t": "op", "v": op, "raw": op, "from": i, "to": i + op.length()})
				i += op.length()
				continue
			if c == "!":
				toks.append({"t": "not", "v": c, "raw": c, "from": i, "to": i + 1})
				i += 1
				continue
			if c == '"' or c == "'":
				i = _read_string(expr, i)
				continue
			if _is_digit(c):
				var j := i
				while j < n and _is_digit(expr[j]):
					j += 1
				if j + 1 < n and expr[j] == "." and _is_digit(expr[j + 1]):
					j += 1
					while j < n and _is_digit(expr[j]):
						j += 1
				toks.append({"t": "num", "v": expr.substr(i, j - i).to_float(), "raw": expr.substr(i, j - i), "from": i, "to": j})
				i = j
				continue
			if expr.substr(i, 5) == "Card.":
				# A card is named by its document id, which may contain "-".
				var j := i + 5
				while j < n and (_is_word(expr[j]) or expr[j] == "-"):
					j += 1
				_path_token(expr, i, j)
				i = j
				continue
			if _is_word_start(c):
				var j := i
				while j < n and (_is_word(expr[j]) or expr[j] == "."):
					j += 1
				_path_token(expr, i, j)
				i = j
				continue
			fail("unexpected character '%s'" % c)

	func _path_token(expr: String, from: int, to: int) -> void:
		var raw := expr.substr(from, to - from)
		var segments := raw.split(".")
		if raw.begins_with("Card."):
			segments = PackedStringArray(["Card", raw.substr(5)])
		toks.append({"t": "path", "v": segments, "raw": raw, "from": from, "to": to})

	func _read_string(expr: String, from: int) -> int:
		var quote := expr[from]
		var value := ""
		var j := from + 1
		while j < expr.length():
			var c := expr[j]
			if c == quote:
				toks.append({"t": "str", "v": value, "raw": expr.substr(from, j + 1 - from), "from": from, "to": j + 1})
				return j + 1
			if c == "\\" and j + 1 < expr.length():
				var nx := expr[j + 1]
				value += "\n" if nx == "n" else ("\t" if nx == "t" else nx)
				j += 2
				continue
			value += c
			j += 1
		toks.append({"t": "str", "v": value, "raw": expr.substr(from), "from": from, "to": expr.length(), "terminated": false})
		return expr.length()

	static func _operator_at(expr: String, i: int) -> String:
		for op: String in ExpressionParser._OPERATORS:
			if expr.substr(i, op.length()) == op:
				return op
		return ""

	static func _is_digit(c: String) -> bool:
		return c >= "0" and c <= "9"

	static func _is_word_start(c: String) -> bool:
		return c == "_" or c == "$" or (c >= "a" and c <= "z") or (c >= "A" and c <= "Z")

	static func _is_word(c: String) -> bool:
		return _is_word_start(c) or _is_digit(c)
