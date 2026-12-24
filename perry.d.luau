-- Type definitions for Perry Luau Modules (SDK ABI 1.0)
-- Place alongside your module or point luau-lsp at this file for autocomplete.

export type PerryDeviceInfo = {
	vid: number,
	pid: number,
	product: string,
	manufacturer: string,
	serial: string,
	simulated: boolean,
}

export type PerryContext = {
	device: PerryDeviceInfo,
}

export type RgbColor = {
	r: number,
	g: number,
	b: number,
}

export type DpiStageState = {
	value: number,
	enabled: boolean,
	color: string?,
}

export type LightingState = {
	mode: string,
	color: string,
	brightness: number,
	speed: number,
	direction: number?,
	symmetry: boolean?,
	user_colors: { string }?,
	palette: { string }?,
	mode_palettes: { [string]: { string } }?,
	mode_colors: { [string]: string }?,
	user_color_mask: number?,
	react_button_mask: number?,
}

export type ButtonBindingEntry = {
	id: string,
	kind: string,
	action: string,
}

export type PerryState = {
	buttons: { ButtonBindingEntry }?,
	active_dpi_stage: number?,
	dpi_stages: { DpiStageState }?,
	polling_rate: number?,
	double_click_ms: number?,
	lighting: LightingState?,
	[string]: any,
}

export type ControlInputSpec = {
	id: string,
	label: string,
	svg_element_id: string?,
	anchor_x: number?,
	anchor_y: number?,
	kind: string?,
	programmable: boolean?,
	supports_macros: boolean?,
	physical_summary: string?,
}

export type ActionOptionSpec = {
	id: string,
	category: string?,
	label: string,
	kind: string?,
	action: string,
	detail: string?,
	host_only: boolean?,
}

export type ControlBindingState = {
	control_id: string,
	kind: string,
	action: string,
	label: string,
}

export type HostInputRule = {
	module_id: string?,
	vid: number?,
	pid: number?,
	source_input_kind: string,
	source_code: number,
	target_kind: string,
	target_action: string,
	allow_keyboard_remap: boolean?,
}

export type LightingZoneSpec = {
	id: string,
	name: string,
	svg_zone_id: string?,
}

export type LightingEffectSpec = {
	id: string,
	name: string,
	description: string?,
	preview_pattern: string?,
	uses_color: boolean?,
	uses_palette: boolean?,
	uses_speed: boolean?,
	uses_brightness: boolean?,
	uses_direction: boolean?,
	uses_reactive_mask: boolean?,
}

export type ColorRangeSpec = {
	kind: ("monochrome" | "indexed" | "rgb4bit" | "rgb8bit")?,
	bit_depth: number?,
	max_distinct_colors: number?,
	indexed_stops: { string }?,
	supports_wheel: boolean?,
	range_label: string?,
}

export type PerfItemSpec = {
	key: string,
	label: string,
	description: string?,
	unit: string?,
	type: (
		"slider"
		| "int_spin"
		| "segmented"
		| "toggle"
		| "dpi_stages"
		| "gamepad_deadzone"
		| "response_curve"
		| "actuation_range"
		| "graphic_eq"
	)?,
	min_val: number?,
	max_val: number?,
	step: number?,
	discrete_steps: { number }?,
	choices: { { string } | { id: string, label: string } }?,
	sub_labels: { string }?,
}

export type PerfSectionSpec = {
	id: string,
	title: string,
	subtitle: string?,
	items: { PerfItemSpec },
}

export type MacroEvent = {
	kind: string,
	value: string,
	delay_ms: number,
}

export type MacroDef = {
	id: string,
	name: string,
	repeat: string,
	repeat_count: number,
	backend: ("host" | "onboard")?,
	events: { MacroEvent },
}

export type MaintenanceActionSpec = {
	id: string,
	label: string,
	description: string?,
	destructive: boolean?,
	requires_online: boolean?,
}

export type TelemetryFrame = {
	active_dpi_stage: number?,
	reactive_input_triggered: boolean?,
	battery_percent: number?,
	charging: boolean?,
	axes: { [string]: number }?,
	status_text: string?,
	state_patch: { [string]: any }?,
	resync_from_device: boolean?,
}

export type DiagnosticReport = {
	ok: boolean,
	in_sync: boolean,
	summary: string,
	divergence_items: { string }?,
	packet_log: string?,
}

export type LightingLivePreview = {
	quantized_hex: string,
	hardware_readout: string?,
	packet_hex: string?,
}

export type PerryDescriptor = {
	device_id: string?,
	display_name: string?,
	manufacturer: string?,
	model_number: string?,
	category: ("mouse" | "keyboard" | "speaker" | "gamepad" | "headset" | "mic" | "monitor" | "other")?,
	transport_name: string?,
	firmware_version: string?,
	capabilities: { [string]: boolean }?,
	default_state: PerryState,
	builtin_presets: { { id: string, name: string?, [string]: any } }?,
	controls: {
		remap_allowed: boolean?,
		policy_notice: string?,
		shell_finishes: { { string } | { id: string, label: string } }?,
		inputs: { ControlInputSpec }?,
		available_actions: { ActionOptionSpec }?,
	}?,
	lighting: {
		color_range: ColorRangeSpec?,
		min_brightness: number?,
		max_brightness: number?,
		min_speed: number?,
		max_speed: number?,
		supports_palette: boolean?,
		palette_variable_size: boolean?,
		default_palette_slots: number?,
		max_palette_slots: number?,
		supports_per_key: boolean?,
		miniature_svg_highlights: { string }?,
		zones: { LightingZoneSpec }?,
		effects: { LightingEffectSpec }?,
		builtin_presets: { any }?,
	}?,
	performance_sections: { PerfSectionSpec }?,
	onboard: {
		has_onboard_memory: boolean?,
		onboard_profile_slots: number?,
		memory_summary: string?,
		firmware_capabilities: { string }?,
	}?,
	maintenance_actions: { MaintenanceActionSpec }?,
	onboard_macros: { [string]: any }?,
}

export type PerryApi = {
	log: (level: string?, msg: string) -> (),
	send_feature: (bytes: { number }) -> boolean,
	get_feature: (report_id: number, length: number) -> { number },
	write_output: (bytes: { number }) -> boolean,
	read_input: (timeout_ms: number?) -> { number },
	poll_activity: () -> boolean,
	sleep_ms: (ms: number) -> (),
	parse_hex: (raw: string) -> RgbColor,
	to_hex: (r: number, g: number, b: number) -> string,
	hex_packet: (bytes: { number }) -> string,
	evdev_code: (name: string) -> number,
	clamp: (v: number, lo: number, hi: number) -> number,
	array: <T>(tbl: { T }?) -> { T },
}

export type PerryModule = {
	init: ((ctx: PerryContext) -> ())?,
	describe: (ctx: PerryContext) -> PerryDescriptor,
	validate_state: ((ctx: PerryContext, state: PerryState) -> PerryState?)?,
	apply_state: ((ctx: PerryContext, state: PerryState, mode: "preview" | "commit") -> string?)?,
	apply_live_lighting: ((ctx: PerryContext, state: PerryState) -> ())?,
	dry_run_summary: ((ctx: PerryContext, state: PerryState) -> string)?,
	read_bindings: ((ctx: PerryContext, state: PerryState) -> { ControlBindingState })?,
	write_binding: ((ctx: PerryContext, state: PerryState, control_id: string, binding: ControlBindingState) -> PerryState?)?,
	build_host_rules: ((ctx: PerryContext, state: PerryState) -> { HostInputRule })?,
	performance_sections: ((ctx: PerryContext, state: PerryState) -> { PerfSectionSpec })?,
	describe_live_color: ((ctx: PerryContext, state: PerryState, hex: string, slot: number) -> LightingLivePreview)?,
	upload_macros: ((ctx: PerryContext, macros: { MacroDef }) -> ())?,
	poll_telemetry: ((ctx: PerryContext) -> TelemetryFrame)?,
	run_diagnostics: ((ctx: PerryContext, state: PerryState) -> DiagnosticReport)?,
	pull_from_device: ((ctx: PerryContext, state: PerryState) -> { state: PerryState, notes: { string }? })?,
	run_maintenance_action: ((ctx: PerryContext, action_id: string, state: PerryState) -> { state: PerryState?, message: string? })?,
}

declare perry: PerryApi
