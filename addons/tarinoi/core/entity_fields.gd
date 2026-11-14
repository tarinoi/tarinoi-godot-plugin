class_name TarinoiEntityFields

# Entity field references: Ent.{template}.{group}.{entity}.{field path}
# ("Writing your own integration" §5.7).
#
# The field path spells the stored entity document — payload.data.rank,
# payload.label — except that a dictionary field, stored as a list of
# { key, value } entries, names an entry by its key: payload.data.stats.strong.score.
# Only scalars are reachable: a plain string, number or boolean template field,
# a list-reference field (which reads as its option's value), and the built-ins.

## Segments in a reference to the entity itself: Ent.template.group.entity.
const ENTITY_SEGMENTS := 4

## Fields outside payload.data a reference may read, with their types.
const BUILTIN_FIELDS := {
	"identifier": "string",
	"payload.label": "string",
	"payload.description": "string",
	"payload.is_player_character": "boolean",
}

const _SCALARS := ["string", "number", "boolean"]


## What a field path reads as on entities of a template: { "data_type": String,
## "list_ref": bool }, or { "issue": String } when the path reaches nothing a
## reference may read. `template` is the entity template's payload.
static func field_type(template: Dictionary, field: PackedStringArray) -> Dictionary:
	var joined := ".".join(field)
	if BUILTIN_FIELDS.has(joined):
		return {"data_type": BUILTIN_FIELDS[joined], "list_ref": false}
	if field.size() <= 2 or field[0] != "payload" or field[1] != "data":
		return {"issue": "unknown field"}
	var props: Array = _arr(template.get("props"))
	var i := 2
	while i < field.size():
		var prop := _find_prop(props, field[i])
		if prop.is_empty():
			return {"issue": "unknown field"}
		if prop.get("data_type") == "dictionary":
			# The next segment names an entry by its key, the one after it a property of the entry.
			if i + 2 >= field.size():
				return {"issue": "unsupported field"}
			props = _arr(prop.get("props"))
			i += 2
			continue
		if i != field.size() - 1:
			return {"issue": "unknown field" if prop.get("data_type") in _SCALARS else "unsupported field"}
		return _scalar_type(prop)
	return {"issue": "unsupported field"}


## Reads a field from an entity document ({ "identifier", "payload" }). Returns
## { "value": Variant } or { "error": String } when the path names nothing on
## this entity, such as a dictionary key it does not have.
static func read(entity: Dictionary, field: PackedStringArray) -> Dictionary:
	var value: Variant = entity
	for i in field.size():
		var seg := field[i]
		if value is Array:
			# A dictionary: name the entry by its key.
			var found := false
			for entry: Variant in (value as Array):
				if entry is Dictionary and (entry as Dictionary).get("key") == seg:
					value = (entry as Dictionary).get("value")
					found = true
					break
			if not found:
				return {"error": "no entry %s" % seg}
			continue
		if not value is Dictionary or not (value as Dictionary).has(seg):
			return {"error": "no field %s" % ".".join(field.slice(0, i + 1))}
		value = (value as Dictionary)[seg]
	return {"value": value}


static func _scalar_type(prop: Dictionary) -> Dictionary:
	var sub_type: Variant = prop.get("sub_type")
	var ref_type: Variant = prop.get("ref_data_type")
	if sub_type == "list-reference" and ref_type is String and not (ref_type as String).is_empty():
		return {"data_type": ref_type, "list_ref": true}
	if (sub_type == null or str(sub_type).is_empty()) and prop.get("data_type") in _SCALARS:
		return {"data_type": prop.get("data_type"), "list_ref": false}
	return {"issue": "unsupported field"}


static func _find_prop(props: Array, prop_name: String) -> Dictionary:
	for p: Variant in props:
		if p is Dictionary and (p as Dictionary).get("name") == prop_name:
			return p as Dictionary
	return {}


static func _arr(v: Variant) -> Array:
	return v as Array if v is Array else []
