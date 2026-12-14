class_name MaterialLibrary
extends RefCounted
## A big, easy-to-grow collection of materials for the properties panel.
##
## Add materials by dropping files into a library folder (default: res://Materials).
## Sub-folders become categories. Two kinds of files are picked up:
##   1. Material resources: .tres / .res / .material
##   2. Texture sets: image files that share a name and end in a map name, e.g.
##        brick_albedo.png, brick_normal.png, brick_roughness.png, brick_ao.png
##      are combined into one "brick" material automatically. Common suffixes are understood
##      (albedo / color / colour / diffuse / basecolor, normal / normalgl, roughness,
##      metallic / metalness, ao / ambientocclusion, emission), as are resolution tags
##      such as _2k, so packs from ambientCG and Poly Haven work as they are.
##
## Folders can be res:// (shipped with the game) or user:// (anything the player drops in).
## You can also register materials from code with MaterialLibrary.register(...).

const MATERIAL_EXTENSIONS := ["tres", "res", "material"]
const TEXTURE_EXTENSIONS := ["png", "jpg", "jpeg", "webp", "tga", "bmp"]

const MAP_NAMES := {
	"albedo": "albedo", "color": "albedo", "colour": "albedo", "basecolor": "albedo",
	"base_color": "albedo", "base_colour": "albedo", "diffuse": "albedo", "diff": "albedo", "col": "albedo",
	"normal": "normal", "normalgl": "normal", "normal_gl": "normal", "nor_gl": "normal", "nrm": "normal",
	"roughness": "roughness", "rough": "roughness",
	"metallic": "metallic", "metalness": "metallic", "metal": "metallic",
	"ao": "ao", "ambientocclusion": "ao", "ambient_occlusion": "ao", "occlusion": "ao",
	"emission": "emission", "emissive": "emission",
}

## Folders scanned by reload(). Set this before the first reload.
static var folders: Array[String] = ["res://Materials"]

static var _entries: Array[Dictionary] = []
static var _by_id: Dictionary = {}
static var _registered: Array[Dictionary] = []
static var _loaded := false

## Goes up every time the list is rebuilt, so UI can notice and refresh itself.
static var revision := 0


## Rescans every folder. Call this again after adding files while the game is running.
static func reload() -> void:
	_entries.clear()
	_by_id.clear()
	for folder in folders:
		_scan_folder(folder, "")
	for item in _registered:
		_entries.append({
			"id": "code:%s/%s" % [item["category"], item["name"]],
			"name": item["name"],
			"category": item["category"],
			"kind": "instance",
			"material": item["material"],
		})
	_entries.sort_custom(_entry_less)
	for entry in _entries:
		_by_id[entry["id"]] = entry
	_loaded = true
	revision += 1


## Adds a material from code, e.g. MaterialLibrary.register("Lava", my_material, "Special").
static func register(material_name: String, material: Material, category: String = "Code") -> void:
	_registered.append({"name": material_name, "category": category, "material": material})
	_loaded = false
	revision += 1


## Every entry: {id, name, category, kind, ...}. Sorted by category, then name.
static func get_entries() -> Array[Dictionary]:
	if not _loaded:
		reload()
	return _entries


static func get_categories() -> Array[String]:
	var result: Array[String] = []
	for entry in get_entries():
		if not result.has(entry["category"]):
			result.append(entry["category"])
	return result


## Returns a brand new Material for the entry (never a shared instance), or null.
static func create_material(id: String) -> Material:
	if not _loaded:
		reload()
	var entry: Dictionary = _by_id.get(id, {})
	if entry.is_empty():
		return null
	match entry["kind"]:
		"resource":
			var loaded = load(entry["path"])
			if loaded is Material:
				return (loaded as Material).duplicate() as Material
			return null
		"instance":
			return (entry["material"] as Material).duplicate() as Material
		_:
			return _build_from_textures(entry["maps"])


# ---------------------------------------------------------------- scanning

static func _scan_folder(path: String, category: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		push_warning("MaterialLibrary: folder not found: " + path)
		return

	var texture_sets := {}
	var seen := {}
	for file_name in dir.get_files():
		# Exported projects list "x.png.import" / "x.tres.remap"; the editor lists both forms.
		var clean := file_name.trim_suffix(".remap").trim_suffix(".import")
		if seen.has(clean):
			continue
		seen[clean] = true

		var extension := clean.get_extension().to_lower()
		var full_path := path.path_join(clean)
		if extension in MATERIAL_EXTENSIONS:
			_entries.append({
				"id": "file:" + full_path,
				"name": clean.get_basename(),
				"category": category,
				"kind": "resource",
				"path": full_path,
			})
		elif extension in TEXTURE_EXTENSIONS:
			var parsed := _classify_texture(clean.get_basename())
			if not parsed.is_empty():
				var stem: String = parsed["stem"]
				if not texture_sets.has(stem):
					texture_sets[stem] = {}
				texture_sets[stem][parsed["map"]] = full_path

	for stem in texture_sets:
		var maps: Dictionary = texture_sets[stem]
		if maps.has("albedo"):  # A set needs at least a colour map.
			_entries.append({
				"id": "textures:" + path.path_join(stem),
				"name": stem,
				"category": category,
				"kind": "textures",
				"maps": maps,
			})

	for sub_folder in dir.get_directories():
		if sub_folder.begins_with("."):
			continue
		_scan_folder(path.path_join(sub_folder), sub_folder if category == "" else category + "/" + sub_folder)


## Splits "Wood_Floor_Normal_GL_2k" into {stem: "Wood_Floor", map: "normal"}. Returns {} if the
## name doesn't end in a known map name.
static func _classify_texture(base_name: String) -> Dictionary:
	var parts := PackedStringArray()
	for token in base_name.replace("-", "_").split("_", false):
		parts.append(token)
	while parts.size() > 1 and _is_resolution_tag(parts[parts.size() - 1]):
		parts.remove_at(parts.size() - 1)

	for take in [2, 1]:  # Try two-word map names ("nor_gl") before one-word ones.
		if parts.size() <= take:
			continue
		var key := "_".join(parts.slice(parts.size() - take)).to_lower()
		if MAP_NAMES.has(key):
			return {"stem": "_".join(parts.slice(0, parts.size() - take)), "map": MAP_NAMES[key]}
	return {}


static func _is_resolution_tag(token: String) -> bool:
	var lowered := token.to_lower()
	if lowered.is_valid_int():
		return true
	return lowered.ends_with("k") and lowered.trim_suffix("k").is_valid_int()


static func _entry_less(a: Dictionary, b: Dictionary) -> bool:
	var category_order := String(a["category"]).naturalnocasecmp_to(String(b["category"]))
	if category_order != 0:
		return category_order < 0
	return String(a["name"]).naturalnocasecmp_to(String(b["name"])) < 0


# ---------------------------------------------------------------- building

static func _build_from_textures(maps: Dictionary) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_texture = _load_texture(maps["albedo"])
	if maps.has("normal"):
		material.normal_enabled = true
		material.normal_texture = _load_texture(maps["normal"])
	if maps.has("roughness"):
		material.roughness = 1.0  # With a texture, this value is a multiplier.
		material.roughness_texture = _load_texture(maps["roughness"])
	if maps.has("metallic"):
		material.metallic = 1.0
		material.metallic_texture = _load_texture(maps["metallic"])
	if maps.has("ao"):
		material.ao_enabled = true
		material.ao_texture = _load_texture(maps["ao"])
	if maps.has("emission"):
		material.emission_enabled = true
		material.emission_texture = _load_texture(maps["emission"])
	return material


static func _load_texture(path: String) -> Texture2D:
	if path.begins_with("res://"):
		return load(path) as Texture2D
	# user:// images aren't imported by the editor, so read the file directly.
	var image := Image.load_from_file(path)
	if image == null or image.is_empty():
		return null
	image.generate_mipmaps()
	return ImageTexture.create_from_image(image)
