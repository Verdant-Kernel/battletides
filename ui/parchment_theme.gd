@tool
class_name ParchmentTheme
extends RefCounted
## Tactile Parchment & Carved Wood UI palette and StyleBoxFlat builders for BATTLETIDES.

const PARCHMENT: Color = Color("#F5EBE0")
const AGED_SCROLL: Color = Color("#E6D5B8")
const AGED_SCROLL_HOVER: Color = Color("#EFE2CB")
const CARVED_OAK: Color = Color("#3B2415")
const CARVED_OAK_DARK: Color = Color("#24150C")
const CARVED_OAK_SLOT: Color = Color("#2A1A10")
const BRASS_TRIM: Color = Color("#B8860B")
const BRASS_BRIGHT: Color = Color("#FFC107")
const INK_DARK: Color = Color("#2B1A10")
const INK_MUTED: Color = Color("#5C4033")
const GOLD_TEXT: Color = Color("#8C5A00")
const WOOD_TRIM_MUTED: Color = Color("#8B6F4E")
const HP_GREEN: Color = Color("#238636")
const HP_RED: Color = Color("#DA3633")
const RECALL_CYAN: Color = Color("#72EFDD")


static func make_oak_panel_style(corner_radius: int = 8, border_width: int = 3) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = CARVED_OAK
	sb.border_color = BRASS_TRIM
	sb.set_border_width_all(border_width)
	sb.set_corner_radius_all(corner_radius)
	sb.content_margin_left = 10.0
	sb.content_margin_right = 10.0
	sb.content_margin_top = 8.0
	sb.content_margin_bottom = 8.0
	sb.shadow_color = Color(0.0, 0.0, 0.0, 0.45)
	sb.shadow_size = 4
	return sb


static func make_parchment_panel_style(corner_radius: int = 8, border_width: int = 3) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = PARCHMENT
	sb.border_color = CARVED_OAK
	sb.set_border_width_all(border_width)
	sb.set_corner_radius_all(corner_radius)
	sb.content_margin_left = 12.0
	sb.content_margin_right = 12.0
	sb.content_margin_top = 10.0
	sb.content_margin_bottom = 10.0
	sb.shadow_color = Color(0.0, 0.0, 0.0, 0.45)
	sb.shadow_size = 6
	return sb


static func make_scroll_card_style(focused: bool = false, affordable: bool = true) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = AGED_SCROLL if affordable else Color("#CFC1AA")
	sb.border_color = BRASS_BRIGHT if focused else (CARVED_OAK if affordable else WOOD_TRIM_MUTED)
	sb.set_border_width_all(3 if focused else 2)
	sb.set_corner_radius_all(6)
	sb.content_margin_left = 8.0
	sb.content_margin_right = 8.0
	sb.content_margin_top = 6.0
	sb.content_margin_bottom = 6.0
	return sb


static func make_empty_slot_style(focused: bool = false) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = CARVED_OAK_SLOT
	sb.border_color = BRASS_BRIGHT if focused else WOOD_TRIM_MUTED
	sb.set_border_width_all(2 if focused else 1)
	sb.set_corner_radius_all(5)
	sb.content_margin_left = 6.0
	sb.content_margin_right = 6.0
	sb.content_margin_top = 4.0
	sb.content_margin_bottom = 4.0
	return sb


static func make_brass_button_style(bg_color: Color = CARVED_OAK, border_color: Color = BRASS_TRIM, border_w: int = 2) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg_color
	sb.border_color = border_color
	sb.set_border_width_all(border_w)
	sb.set_corner_radius_all(6)
	sb.content_margin_left = 10.0
	sb.content_margin_right = 10.0
	sb.content_margin_top = 6.0
	sb.content_margin_bottom = 6.0
	return sb


static func make_progress_bg(bg_color: Color = CARVED_OAK_DARK, border_color: Color = WOOD_TRIM_MUTED) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg_color
	sb.border_color = border_color
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(4)
	return sb


static func make_progress_fill(fill_color: Color = HP_GREEN) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = fill_color
	sb.set_corner_radius_all(3)
	return sb
