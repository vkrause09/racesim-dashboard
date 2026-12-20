//! Widget-based dashboard layout editor. Runs in its own window/process.

const std = @import("std");
const rl = @import("raylib");
const gui = @import("raygui");

const tel = @import("telemetry.zig");
const units = @import("units.zig");
const layout = @import("layout.zig");
const paths = @import("paths.zig");
const render = @import("render.zig");
const builtins = @import("builtins.zig");
const demo_backend = @import("backends/demo.zig");
const ui_font = @import("font.zig");
const config = @import("config.zig");
const ui_input = @import("ui_input.zig");
const color_picker = @import("color_picker.zig");

const Store = paths.Store;

// ---------------------------------------------------------------------------
// Small shared helpers
// ---------------------------------------------------------------------------

fn zSlice(buf: []u8) [:0]u8 {
    const len = std.mem.indexOfScalar(u8, buf, 0) orelse (if (buf.len > 0) buf.len - 1 else 0);
    return buf[0..len :0];
}

fn setBuf(buf: []u8, s: []const u8) void {
    if (buf.len == 0) return;
    const n = @min(s.len, buf.len - 1);
    @memcpy(buf[0..n], s[0..n]);
    buf[n] = 0;
}

fn bufStr(buf: []const u8) []const u8 {
    const len = std.mem.indexOfScalar(u8, buf, 0) orelse buf.len;
    return buf[0..len];
}

fn fmtZ(buf: []u8, comptime fmt: []const u8, args: anytype) [:0]const u8 {
    if (buf.len == 0) return "";
    const s = std.fmt.bufPrint(buf[0 .. buf.len - 1], fmt, args) catch "";
    buf[s.len] = 0;
    return buf[0..s.len :0];
}

fn rect(x: f32, y: f32, w: f32, h: f32) rl.Rectangle {
    return .{ .x = x, .y = y, .width = w, .height = h };
}

/// Scales the editor's designed-at-13px label sizes up for readability.
fn scaledSize(size: i32) i32 {
    return @max(1, @as(i32, @intFromFloat(@round(@as(f32, @floatFromInt(size)) * 1.22))));
}

fn drawText(s: []const u8, x: i32, y: i32, size: i32, col: rl.Color) void {
    ui_font.drawText(s, @floatFromInt(x), @floatFromInt(y), scaledSize(size), col);
}

fn drawTextF(s: []const u8, x: f32, y: f32, size: i32, col: rl.Color) void {
    ui_font.drawText(s, x, y, scaledSize(size), col);
}

fn textWidth(s: []const u8, size: i32) f32 {
    return ui_font.textWidth(s, scaledSize(size));
}

fn fitFontPx(s: []const u8, max_w: f32, size: i32) i32 {
    var sz: i32 = scaledSize(size);
    const limit = @max(4.0, max_w);
    while (sz > 10 and ui_font.textWidth(s, sz) > limit) sz -= 1;
    return sz;
}

fn drawCenteredFitted(s: []const u8, bounds: rl.Rectangle, size: i32, col: rl.Color) void {
    const sz = fitFontPx(s, bounds.width - 10.0, size);
    const tw = ui_font.textWidth(s, sz);
    const sf: f32 = @floatFromInt(sz);
    ui_font.drawText(s, bounds.x + (bounds.width - tw) * 0.5, bounds.y + (bounds.height - sf) * 0.5 - 1.0, sz, col);
}

fn buttonZ(bounds: rl.Rectangle, text: []const u8) bool {
    if (bounds.width <= 2.0 or bounds.height <= 2.0) return false;
    const locked = gui.isLocked();
    const hover = !locked and rl.checkCollisionPointRec(rl.getMousePosition(), bounds);
    const pressed = hover and rl.isMouseButtonDown(.left);
    const bg = if (pressed)
        mixHex(col_panel, col_accent, 0.28)
    else if (hover)
        mixHex(col_panel, col_accent, 0.16)
    else
        mixHex(col_bg, col_panel, 0.55);
    rl.drawRectangleRec(bounds, bg);
    rl.drawRectangleLinesEx(bounds, 1.0, if (hover) col_accent else mixHex(col_border, col_text, 0.12));
    drawCenteredFitted(text, bounds, 16, if (locked) col_muted else col_text);
    return hover and rl.isMouseButtonPressed(.left);
}

fn toggleButtonZ(bounds: rl.Rectangle, text: []const u8, active: bool) bool {
    if (bounds.width <= 2.0 or bounds.height <= 2.0) return false;
    const locked = gui.isLocked();
    const hover = !locked and rl.checkCollisionPointRec(rl.getMousePosition(), bounds);
    const bg = if (active)
        col_accent
    else if (hover)
        mixHex(col_panel, col_accent, 0.16)
    else
        mixHex(col_bg, col_panel, 0.55);
    rl.drawRectangleRec(bounds, bg);
    rl.drawRectangleLinesEx(bounds, 1.0, if (active or hover) col_accent else mixHex(col_border, col_text, 0.12));
    const txt_col = if (active)
        color_picker.contrastText(col_accent)
    else if (locked)
        col_muted
    else
        col_text;
    drawCenteredFitted(text, bounds, 16, txt_col);
    return !locked and hover and rl.isMouseButtonPressed(.left);
}

fn toggleSwitchZ(bounds: rl.Rectangle, text: []const u8, active: bool) bool {
    if (bounds.width <= 2.0 or bounds.height <= 2.0) return false;
    const locked = gui.isLocked();
    const hover = !locked and rl.checkCollisionPointRec(rl.getMousePosition(), bounds);
    const bg = if (active)
        col_accent
    else if (hover)
        mixHex(col_panel, col_accent, 0.16)
    else
        mixHex(col_bg, col_panel, 0.55);
    rl.drawRectangleRec(bounds, bg);
    rl.drawRectangleLinesEx(bounds, 1.0, if (active or hover) col_accent else mixHex(col_border, col_text, 0.12));
    const txt_col = if (active)
        color_picker.contrastText(col_accent)
    else if (locked)
        col_muted
    else
        col_text;
    const pad: f32 = 10.0;
    const state = if (active) "ON" else "OFF";
    const st_sz: i32 = 14;
    const stw = ui_font.textWidth(state, st_sz);
    const sz = fitFontPx(text, bounds.width - pad * 2.0 - stw - 10.0, 16);
    const sf: f32 = @floatFromInt(sz);
    const stf: f32 = @floatFromInt(st_sz);
    ui_font.drawText(text, bounds.x + pad, bounds.y + (bounds.height - sf) * 0.5 - 1.0, sz, txt_col);
    ui_font.drawText(state, bounds.x + bounds.width - pad - stw, bounds.y + (bounds.height - stf) * 0.5 - 1.0, st_sz, txt_col);
    return !locked and hover and rl.isMouseButtonPressed(.left);
}

// ---------------------------------------------------------------------------
// Hover tooltips
// ---------------------------------------------------------------------------

var g_tip: []const u8 = "";
var g_tip_bounds: rl.Rectangle = .{ .x = -1, .y = -1, .width = 0, .height = 0 };
var g_tip_since: f64 = 0;

/// Registers a tooltip for a control. The first control under the mouse in a
/// frame wins; `drawTip` renders it once the pointer has rested briefly.
fn tip(bounds: rl.Rectangle, text: []const u8) void {
    if (!rl.checkCollisionPointRec(rl.getMousePosition(), bounds)) return;
    if (bounds.x != g_tip_bounds.x or bounds.y != g_tip_bounds.y) {
        g_tip_bounds = bounds;
        g_tip_since = rl.getTime();
    }
    g_tip = text;
}

fn drawTip() void {
    const t = g_tip;
    g_tip = "";
    if (t.len == 0) return;
    if (rl.getTime() - g_tip_since < 0.35) return;
    const pad: f32 = 8.0;
    const w = textWidth(t, 13) + pad * 2.0;
    const h: f32 = 24.0;
    const mouse = rl.getMousePosition();
    const sw: f32 = @floatFromInt(rl.getScreenWidth());
    const sh: f32 = @floatFromInt(rl.getScreenHeight());
    var x = mouse.x + 16.0;
    var y = mouse.y + 18.0;
    if (x + w > sw - 6.0) x = @max(6.0, mouse.x - w - 16.0);
    if (y + h > sh - 6.0) y = @max(6.0, mouse.y - h - 18.0);
    const r = rect(x, y, w, h);
    rl.drawRectangleRec(r, rl.Color{ .r = 0x16, .g = 0x1b, .b = 0x26, .a = 252 });
    rl.drawRectangleLinesEx(r, 1.0, col_border);
    drawTextF(t, x + pad, y + 5.0, 13, col_text);
}

fn kindDesc(kind: layout.Kind) []const u8 {
    return switch (kind) {
        .panel => "Plain rectangle for grouping widgets. Colour it on the Colors tab.",
        .text => "Static text label. Optionally bound to a channel to show its unit.",
        .value => "Big number driven by a telemetry channel (speed, RPM, lap time, ...).",
        .bar => "Horizontal or vertical bar that fills with a channel.",
        .tach => "RPM strip whose segments light up toward the redline.",
        .tyres => "Four tyre boxes: temperature colour, pressures, optional brake and wear bars.",
        .lamp => "Indicator light that is lit or flashing based on channels (e.g. TC).",
        .gear => "Large current-gear character with a redline flash.",
        .shift_light => "Overlay shape that triggers near the redline.",
        .waiting => "Message shown until the game connects.",
        .image => "Custom image that can switch between two pictures (e.g. TC light off/on).",
    };
}

const TextEdit = enum { none, started, stopped };

fn textField(active: anytype, field: @TypeOf(active.*), bounds: rl.Rectangle, buf: []u8) TextEdit {
    const r = ui_input.edit(active, field, bounds, buf, 16, false);
    return switch (r) {
        .none => .none,
        .started => .started,
        .stopped => .stopped,
    };
}

fn colorOr(s: []const u8, fallback: rl.Color) rl.Color {
    return render.parseColor(s) orelse fallback;
}

fn hexColor(v: u32) i32 {
    return @bitCast(v);
}

var col_bg = rl.Color{ .r = 0x0e, .g = 0x11, .b = 0x17, .a = 255 };
var col_panel = rl.Color{ .r = 0x15, .g = 0x19, .b = 0x21, .a = 255 };
var col_border = rl.Color{ .r = 0x28, .g = 0x30, .b = 0x3e, .a = 255 };
var col_text = rl.Color{ .r = 0xe6, .g = 0xe9, .b = 0xef, .a = 255 };
var col_muted = rl.Color{ .r = 0x96, .g = 0x9b, .b = 0xa5, .a = 255 };
var col_accent = rl.Color{ .r = 0x64, .g = 0xc8, .b = 0xff, .a = 255 };
var col_good = rl.Color{ .r = 0x3f, .g = 0xd4, .b = 0x7f, .a = 255 };
var col_bad = rl.Color{ .r = 0xff, .g = 0x6b, .b = 0x6b, .a = 255 };
var col_handle = rl.Color{ .r = 0xf4, .g = 0xf7, .b = 0xff, .a = 255 };

fn applyTheme(theme: config.Theme) void {
    col_bg = colorOr(theme.bg, col_bg);
    col_panel = colorOr(theme.panel, col_panel);
    col_border = colorOr(theme.border, col_border);
    col_text = colorOr(theme.text, col_text);
    col_muted = colorOr(theme.muted, col_muted);
    col_accent = colorOr(theme.accent, col_accent);
    col_good = colorOr(theme.good, col_good);
    col_bad = colorOr(theme.bad, col_bad);
    col_handle = col_text;
    applyUiStyle();
}

fn toHex(c: rl.Color) u32 {
    return (@as(u32, c.r) << 24) | (@as(u32, c.g) << 16) | (@as(u32, c.b) << 8) | c.a;
}

fn mixHex(a: rl.Color, b: rl.Color, t: f32) rl.Color {
    const k = std.math.clamp(t, 0, 1);
    const f = struct {
        fn lerp(x: u8, y: u8, q: f32) u8 {
            return @intFromFloat(@as(f32, @floatFromInt(x)) + (@as(f32, @floatFromInt(y)) - @as(f32, @floatFromInt(x))) * q);
        }
    };
    return .{ .r = f.lerp(a.r, b.r, k), .g = f.lerp(a.g, b.g, k), .b = f.lerp(a.b, b.b, k), .a = 255 };
}

fn applyUiStyle() void {
    @setEvalBranchQuota(200000);
    const field_bg = mixHex(col_bg, col_panel, 0.5);
    const focused_bg = mixHex(col_panel, col_accent, 0.12);
    const pressed_bg = mixHex(col_panel, col_accent, 0.22);
    const disabled_bg = mixHex(col_bg, col_panel, 0.25);
    gui.setStyle(.default, .background_color, hexColor(toHex(col_bg)));
    gui.setStyle(.default, .line_color, hexColor(toHex(col_border)));
    gui.setStyle(.default, .text_size, 17);
    gui.setStyle(.default, .text_spacing, 1);
    inline for (.{ .button, .toggle, .checkbox, .combobox, .dropdownbox, .textbox, .valuebox, .slider, .listview, .progressbar, .statusbar }) |c| {
        gui.setStyle(c, .border_color_normal, hexColor(toHex(mixHex(col_border, col_text, 0.12))));
        gui.setStyle(c, .base_color_normal, hexColor(toHex(field_bg)));
        gui.setStyle(c, .text_color_normal, hexColor(toHex(col_text)));
        gui.setStyle(c, .border_color_focused, hexColor(toHex(col_accent)));
        gui.setStyle(c, .base_color_focused, hexColor(toHex(focused_bg)));
        gui.setStyle(c, .text_color_focused, hexColor(toHex(col_text)));
        gui.setStyle(c, .border_color_pressed, hexColor(toHex(col_accent)));
        gui.setStyle(c, .base_color_pressed, hexColor(toHex(pressed_bg)));
        gui.setStyle(c, .text_color_pressed, hexColor(toHex(col_text)));
        gui.setStyle(c, .border_color_disabled, hexColor(toHex(mixHex(col_border, col_bg, 0.5))));
        gui.setStyle(c, .base_color_disabled, hexColor(toHex(disabled_bg)));
        gui.setStyle(c, .text_color_disabled, hexColor(toHex(col_muted)));
        gui.setStyle(c, .border_width, 1);
        gui.setStyle(c, .text_padding, 6);
    }
    ui_input.setColors(field_bg, focused_bg, col_border, col_text, col_muted, col_accent);
}

const EdRegions = struct {
    toolbar: rl.Rectangle,
    palette: rl.Rectangle,
    canvas: rl.Rectangle,
    inspector: rl.Rectangle,
    status: rl.Rectangle,
};

fn edRegions() EdRegions {
    const sw: f32 = @floatFromInt(rl.getScreenWidth());
    const sh: f32 = @floatFromInt(rl.getScreenHeight());
    const top: f32 = 46;
    const bottom: f32 = 24;
    const left: f32 = 190;
    const right: f32 = 380;
    const mid_h = @max(120.0, sh - top - bottom);
    return .{
        .toolbar = rect(0, 0, sw, top),
        .status = rect(0, sh - bottom, sw, bottom),
        .palette = rect(0, top, left, mid_h),
        .canvas = rect(left, top, @max(120.0, sw - left - right), mid_h),
        .inspector = rect(sw - right, top, right, mid_h),
    };
}

// ---------------------------------------------------------------------------
// Editor state
// ---------------------------------------------------------------------------

const EdField = enum {
    none,
    // Layout.
    lay_id,
    lay_name,
    lay_w,
    lay_h,
    lay_bg,
    // Geometry.
    x,
    y,
    w,
    h,
    // Numeric style/behaviour.
    font_size,
    label_size,
    text_offset_y,
    decimals,
    border_width,
    opacity,
    gap,
    segments,
    threshold,
    blink_ms,
    min,
    max,
    rotation,
    corner_radius,
    arc_degrees,
    start_angle,
    bar_thickness,
    // Strings.
    text,
    label,
    prefix,
    color,
    color2,
    fill,
    track,
    border,
    reverse_color,
    flash_color,
    label_color,
    accent_color,
    on_fill,
    off_fill,
    on_text_color,
    off_text_color,
    on_border,
    off_border,
    throttle_color,
    brake_color,
    clutch_color,
    handbrake_color,
    image_off,
    image_on,
};

const PickerKind = enum {
    none,
    channel,
    channel2,
    corner,
    @"align",
    valign,
    shape,
    orientation,
    edge,
    unsupported,
    scale,
    layout,
    import_layout,
    image_off,
    image_on,
};

fn toggleGroupCount(kind: PickerKind) usize {
    return switch (kind) {
        .corner => 4,
        .@"align" => 3,
        .valign => 3,
        .shape => 3,
        .orientation => 2,
        .edge => 4,
        .unsupported => 3,
        .scale => 2,
        else => 0,
    };
}

fn toggleGroupLabel(kind: PickerKind, idx: usize) []const u8 {
    return switch (kind) {
        .corner => (@as(tel.Corner, @enumFromInt(idx))).label(),
        .@"align" => switch (@as(layout.Align, @enumFromInt(idx))) {
            .left => "Left",
            .center => "Center",
            .right => "Right",
        },
        .valign => switch (@as(layout.VAlign, @enumFromInt(idx))) {
            .top => "Top",
            .middle => "Middle",
            .bottom => "Bottom",
        },
        .shape => switch (@as(layout.Shape, @enumFromInt(idx))) {
            .rect => "Rect",
            .rounded => "Round",
            .circle => "Circle",
        },
        .orientation => switch (@as(layout.Orientation, @enumFromInt(idx))) {
            .horizontal => "Horiz",
            .vertical => "Vert",
        },
        .edge => switch (@as(layout.Edge, @enumFromInt(idx))) {
            .top => "Top",
            .bottom => "Bottom",
            .left => "Left",
            .right => "Right",
        },
        .unsupported => switch (@as(layout.Unsupported, @enumFromInt(idx))) {
            .placeholder => "Dash",
            .hide => "Hide",
            .zero => "Zero",
        },
        .scale => switch (@as(layout.Scale, @enumFromInt(idx))) {
            .fit => "Fit",
            .cover => "Cover",
        },
        else => "",
    };
}

const Picker = struct {
    kind: PickerKind = .none,
    open: bool = false,
    fresh: bool = false,
    scroll: f32 = 0,
    query: [64]u8 = @splat(0),
    query_len: usize = 0,
    matches: [256]usize = undefined,
    match_count: usize = 0,
    sel: usize = 0,
    anchor: rl.Rectangle = .{ .x = 0, .y = 0, .width = 0, .height = 0 },
};

const AlignAction = enum { left, center_h, right, top, center_v, bottom };

const DragMode = enum {
    none,
    move,
    resize_tl,
    resize_tr,
    resize_bl,
    resize_br,
};

const StartRect = struct {
    x: f32 = 0,
    y: f32 = 0,
    w: f32 = 0,
    h: f32 = 0,
};

const FileEntry = struct {
    name: []const u8,
    is_dir: bool,
};

const max_history = 64;

const Editor = struct {
    io: std.Io,
    gpa: std.mem.Allocator,
    arena: std.heap.ArenaAllocator,
    store: *Store,
    layout: layout.Layout = .{},
    rend: render.Renderer,
    demo: demo_backend.Backend = .{},
    preview: bool = true,
    grid: bool = true,
    snap: bool = true,
    grid_size: f32 = 16,
    zoom: f32 = 1,
    pan: rl.Vector2 = .{ .x = 0, .y = 0 },
    fit_pending: bool = true,
    selected_id: u32 = 0,
    inspector_tab: i32 = 0,
    inspector_scroll: f32 = 0,
    inspector_content: f32 = 0,
    palette_scroll: f32 = 0,
    active: EdField = .none,
    active_bounds: rl.Rectangle = .{ .x = 0, .y = 0, .width = 0, .height = 0 },
    edit_buf: [512]u8 = @splat(0),
    session_field: EdField = .none,
    picker: Picker = .{},
    cp: color_picker.State = .{},
    color_field: EdField = .none,
    file_open: bool = false,
    file_fresh: bool = false,
    file_field: EdField = .none,
    file_dir: [512]u8 = @splat(0),
    file_entries: []FileEntry = &.{},
    file_entries_owned: bool = false,
    file_scroll: f32 = 0,
    file_drives: [26]bool = @splat(false),
    file_error: [256]u8 = @splat(0),
    drag: DragMode = .none,
    drag_start_mouse: rl.Vector2 = .{ .x = 0, .y = 0 },
    drag_start_rect: StartRect = .{},
    drag_changed: bool = false,
    history: std.ArrayList([]u8) = .empty,
    hist_index: usize = 0,
    dirty: bool = false,
    layouts: [][]const u8 = &.{},
    images: [][]const u8 = &.{},
    msg_buf: [256]u8 = @splat(0),
    msg_error: bool = false,

    fn create(init_proc: std.process.Init, store: *Store) !Editor {
        const arena = std.heap.ArenaAllocator.init(init_proc.gpa);
        errdefer arena.deinit();
        const font_path = resolveFont(store) catch try store.gpa.dupe(u8, "");
        defer store.gpa.free(font_path);
        const rend = try render.Renderer.init(store.gpa, font_path, store.data_dir);
        return .{
            .io = init_proc.io,
            .gpa = init_proc.gpa,
            .arena = arena,
            .store = store,
            .rend = rend,
        };
    }

    fn deinit(self: *Editor) void {
        self.freeFileEntries();
        for (self.history.items) |b| self.gpa.free(b);
        self.history.deinit(self.gpa);
        self.rend.deinit();
        self.arena.deinit();
    }

    fn freeFileEntries(self: *Editor) void {
        if (!self.file_entries_owned) {
            self.file_entries = &.{};
            return;
        }
        for (self.file_entries) |e| self.gpa.free(e.name);
        self.gpa.free(self.file_entries);
        self.file_entries = &.{};
        self.file_entries_owned = false;
    }

    fn mem(self: *Editor) std.mem.Allocator {
        return self.arena.allocator();
    }

    fn setMsg(self: *Editor, is_error: bool, comptime fmt: []const u8, args: anytype) void {
        const s = std.fmt.bufPrint(self.msg_buf[0 .. self.msg_buf.len - 1], fmt, args) catch "";
        self.msg_buf[s.len] = 0;
        self.msg_error = is_error;
    }

    fn selectedWidget(self: *Editor) ?*layout.Widget {
        if (self.selected_id == 0) return null;
        return self.layout.findWidget(self.selected_id);
    }

    fn refreshLayouts(self: *Editor) void {
        self.layouts = scanLayouts(self.store, self.mem());
        self.images = scanImages(self.store, self.mem());
    }

    fn refreshImages(self: *Editor) void {
        self.images = scanImages(self.store, self.mem());
    }

    // -----------------------------------------------------------------------
    // File browser (for image widgets)
    // -----------------------------------------------------------------------

    fn setFileError(self: *Editor, comptime fmt: []const u8, args: anytype) void {
        const s = std.fmt.bufPrint(self.file_error[0 .. self.file_error.len - 1], fmt, args) catch "";
        self.file_error[s.len] = 0;
    }

    fn imageTarget(self: *Editor, field: EdField) ?*[]const u8 {
        const w = self.selectedWidget() orelse return null;
        return switch (field) {
            .image_off => &w.image_off,
            .image_on => &w.image_on,
            else => null,
        };
    }

    fn scanDrives(self: *Editor) void {
        self.file_drives = @splat(false);
        if (@import("builtin").os.tag != .windows) return;
        var i: usize = 0;
        while (i < 26) : (i += 1) {
            const letter: u8 = @intCast('A' + i);
            var pbuf: [8]u8 = .{ letter, ':', '\\', 0, 0, 0, 0, 0 };
            std.Io.Dir.cwd().access(self.store.io, pbuf[0..3], .{}) catch continue;
            self.file_drives[i] = true;
        }
    }

    fn loadFileDir(self: *Editor, dir: []const u8) void {
        // Copy through a local buffer: callers may pass a slice of `file_dir`.
        var tmp: [512]u8 = @splat(0);
        setBuf(&tmp, dir);
        setBuf(&self.file_dir, bufStr(&tmp));
        self.file_error[0] = 0;
        self.file_scroll = 0;
        self.freeFileEntries();
        var dir_handle = std.Io.Dir.cwd().openDir(self.store.io, bufStr(&self.file_dir), .{ .iterate = true }) catch |err| {
            self.setFileError("Cannot open folder: {s}", .{@errorName(err)});
            return;
        };
        defer dir_handle.close(self.store.io);
        var entries = std.ArrayList(FileEntry).empty;
        defer entries.deinit(self.gpa);
        var it = dir_handle.iterate();
        while (it.next(self.store.io) catch null) |entry| {
            if (entry.kind == .directory) {
                const name = self.gpa.dupe(u8, entry.name) catch continue;
                entries.append(self.gpa, .{ .name = name, .is_dir = true }) catch self.gpa.free(name);
                continue;
            }
            const exts = [_][]const u8{ ".png", ".jpg", ".jpeg", ".bmp", ".tga", ".gif", ".qoi" };
            var ok = false;
            for (exts) |ext| {
                if (entry.name.len > ext.len and std.ascii.eqlIgnoreCase(entry.name[entry.name.len - ext.len ..], ext)) {
                    ok = true;
                    break;
                }
            }
            if (!ok) continue;
            const name = self.gpa.dupe(u8, entry.name) catch continue;
            entries.append(self.gpa, .{ .name = name, .is_dir = false }) catch self.gpa.free(name);
        }
        const slice: []FileEntry = entries.toOwnedSlice(self.gpa) catch &.{};
        if (slice.len > 0) self.file_entries_owned = true;
        std.mem.sort(FileEntry, slice, {}, struct {
            fn less(_: void, a: FileEntry, b: FileEntry) bool {
                if (a.is_dir != b.is_dir) return a.is_dir;
                return std.ascii.lessThanIgnoreCase(a.name, b.name);
            }
        }.less);
        self.file_entries = slice;
    }

    fn openFileBrowser(self: *Editor, field: EdField) void {
        self.picker.open = false;
        self.cp.close();
        self.active = .none;
        self.session_field = .none;
        self.file_open = true;
        self.file_fresh = true;
        self.file_field = field;
        self.scanDrives();
        const start = self.store.path("assets/images") catch null;
        if (start) |s| {
            defer self.store.gpa.free(s);
            self.loadFileDir(s);
        } else {
            self.loadFileDir(self.store.data_dir);
        }
    }

    fn fileGoUp(self: *Editor) void {
        var pbuf: [512]u8 = @splat(0);
        const cur = bufStr(&self.file_dir);
        if (std.fs.path.dirname(cur)) |parent| {
            if (!std.mem.eql(u8, parent, cur)) {
                setBuf(&pbuf, parent);
                self.loadFileDir(bufStr(&pbuf));
            }
        }
    }

    fn filePick(self: *Editor, name: []const u8) void {
        const target = self.imageTarget(self.file_field) orelse {
            self.file_open = false;
            return;
        };
        const cur = bufStr(&self.file_dir);
        const full = std.fs.path.join(self.gpa, &.{ cur, name }) catch return;
        defer self.gpa.free(full);
        const bytes = std.Io.Dir.cwd().readFileAlloc(self.store.io, full, self.gpa, .limited(32 * 1024 * 1024)) catch |err| {
            self.setFileError("Cannot read image: {s}", .{@errorName(err)});
            return;
        };
        defer self.gpa.free(bytes);
        // Copy into data/assets/images so the layout stays self-contained.
        const base = std.fs.path.basename(name);
        var chosen_buf: [256]u8 = undefined;
        var chosen_len: usize = 0;
        var try_n: usize = 0;
        while (try_n < 100) : (try_n += 1) {
            const candidate = if (try_n == 0)
                std.fmt.bufPrint(&chosen_buf, "assets/images/{s}", .{base}) catch break
            else
                std.fmt.bufPrint(&chosen_buf, "assets/images/{d}_{s}", .{ try_n, base }) catch break;
            if (self.store.exists(candidate)) continue;
            self.store.writeAtomic(candidate, bytes) catch |err| {
                self.setFileError("Cannot copy image: {s}", .{@errorName(err)});
                return;
            };
            chosen_len = candidate.len;
            break;
        }
        if (chosen_len == 0) {
            self.setFileError("Cannot copy image.", .{});
            return;
        }
        const rel = self.mem().dupe(u8, chosen_buf[0..chosen_len]) catch return;
        target.* = rel;
        self.noteEdit(self.file_field);
        self.refreshImages();
        self.file_open = false;
        self.file_field = .none;
        self.setMsg(false, "Image imported: {s}", .{rel});
    }

    fn drawFileBrowser(self: *Editor) void {
        const sw: f32 = @floatFromInt(rl.getScreenWidth());
        const sh: f32 = @floatFromInt(rl.getScreenHeight());
        const pw: f32 = @min(780.0, sw - 32.0);
        const ph: f32 = @min(600.0, sh - 32.0);
        const px = (sw - pw) * 0.5;
        const py = (sh - ph) * 0.5;
        const panel = rect(px, py, pw, ph);
        const fresh = self.file_fresh;
        self.file_fresh = false;
        const mouse = rl.getMousePosition();
        rl.drawRectangle(0, 0, @intFromFloat(sw), @intFromFloat(sh), rl.Color{ .r = 0, .g = 0, .b = 0, .a = 120 });
        rl.drawRectangleRec(panel, col_panel);
        rl.drawRectangleLinesEx(panel, 1.0, col_accent);
        drawTextF("PICK IMAGE FILE", px + 14.0, py + 10.0, 14, col_accent);
        const up_b = rect(px + pw - 190.0, py + 10.0, 80.0, 28.0);
        if (buttonZ(up_b, "Up")) self.fileGoUp();
        const cancel_b = rect(px + pw - 102.0, py + 10.0, 88.0, 28.0);
        if (buttonZ(cancel_b, "Cancel")) {
            self.file_open = false;
            self.file_field = .none;
            return;
        }
        // Drive shortcuts.
        var dx = px + 14.0;
        var di: usize = 0;
        while (di < 26) : (di += 1) {
            if (!self.file_drives[di]) continue;
            var dbuf: [4]u8 = .{ @intCast('A' + di), ':', 0, 0 };
            const db = rect(dx, py + 46.0, 38.0, 26.0);
            if (buttonZ(db, dbuf[0..2])) {
                var pbuf: [4]u8 = .{ @intCast('A' + di), ':', '\\', 0 };
                self.loadFileDir(pbuf[0..3]);
            }
            dx += 42.0;
        }
        // Current directory path.
        drawTextF(bufStr(&self.file_dir), px + 14.0, py + 84.0, 13, col_muted);

        const list = rect(px + 14.0, py + 108.0, pw - 28.0, ph - 122.0);
        rl.drawRectangleRec(list, col_bg);
        rl.drawRectangleLinesEx(list, 1.0, col_border);
        const row_h: f32 = 30.0;
        const total_h = @as(f32, @floatFromInt(self.file_entries.len)) * row_h;
        const max_scroll = @max(0.0, total_h - list.height);
        if (rl.checkCollisionPointRec(mouse, list)) {
            self.file_scroll = std.math.clamp(self.file_scroll - rl.getMouseWheelMove() * row_h * 2.0, 0.0, max_scroll);
        }
        if (self.file_error[0] != 0) {
            drawTextF(bufStr(&self.file_error), list.x + 10.0, list.y + 8.0, 13, col_bad);
        } else if (self.file_entries.len == 0) {
            drawTextF("No subfolders or images in this folder.", list.x + 10.0, list.y + 8.0, 13, col_muted);
        }
        rl.beginScissorMode(@intFromFloat(list.x), @intFromFloat(list.y), @intFromFloat(list.width), @intFromFloat(list.height));
        var clicked: ?usize = null;
        for (self.file_entries, 0..) |e, i| {
            const ey = list.y + @as(f32, @floatFromInt(i)) * row_h - self.file_scroll;
            if (ey + row_h < list.y or ey > list.y + list.height) continue;
            const er = rect(list.x + 4.0, ey + 2.0, list.width - 8.0, row_h - 4.0);
            const hover = rl.checkCollisionPointRec(mouse, er);
            if (hover) rl.drawRectangleRec(er, rl.Color{ .r = 0x1b, .g = 0x20, .b = 0x2b, .a = 255 });
            var lbuf: [300]u8 = undefined;
            const label = if (e.is_dir)
                fmtZ(&lbuf, "[DIR]  {s}", .{e.name})
            else
                fmtZ(&lbuf, "{s}", .{e.name});
            drawTextF(label, er.x + 8.0, er.y + 5.0, 13, if (e.is_dir) col_accent else col_text);
            if (!fresh and hover and rl.isMouseButtonPressed(.left)) clicked = i;
        }
        rl.endScissorMode();
        if (clicked) |ci| {
            const e = self.file_entries[ci];
            if (e.is_dir) {
                const cur = bufStr(&self.file_dir);
                const joined = std.fs.path.join(self.gpa, &.{ cur, e.name }) catch return;
                defer self.gpa.free(joined);
                var pbuf: [512]u8 = @splat(0);
                setBuf(&pbuf, joined);
                self.loadFileDir(bufStr(&pbuf));
            } else {
                var nbuf: [300]u8 = @splat(0);
                setBuf(&nbuf, e.name);
                self.filePick(bufStr(&nbuf));
            }
        }
    }

    fn serialize(self: *Editor) ?[]u8 {
        return layout.save(self.gpa, &self.layout) catch null;
    }

    fn freeHistory(self: *Editor) void {
        for (self.history.items) |b| self.gpa.free(b);
        self.history.items.len = 0;
        self.hist_index = 0;
    }

    fn resetHistory(self: *Editor) void {
        self.freeHistory();
        if (self.serialize()) |bytes| {
            self.history.append(self.gpa, bytes) catch {
                self.gpa.free(bytes);
            };
        }
        self.hist_index = if (self.history.items.len > 0) self.history.items.len - 1 else 0;
    }

    fn commitHistory(self: *Editor) void {
        const bytes = self.serialize() orelse return;
        // Drop any redo branch.
        var i = self.hist_index + 1;
        while (i < self.history.items.len) : (i += 1) self.gpa.free(self.history.items[i]);
        if (self.hist_index + 1 < self.history.items.len) {
            self.history.items.len = self.hist_index + 1;
        }
        if (self.history.items.len >= max_history) {
            self.gpa.free(self.history.items[0]);
            var j: usize = 1;
            while (j < self.history.items.len) : (j += 1) self.history.items[j - 1] = self.history.items[j];
            self.history.items.len -= 1;
            if (self.hist_index > 0) self.hist_index -= 1;
        }
        self.history.append(self.gpa, bytes) catch {
            self.gpa.free(bytes);
            return;
        };
        self.hist_index = self.history.items.len - 1;
        self.dirty = true;
        self.session_field = .none;
    }

    fn replaceHistoryCurrent(self: *Editor) void {
        const bytes = self.serialize() orelse return;
        if (self.hist_index < self.history.items.len) {
            self.gpa.free(self.history.items[self.hist_index]);
            self.history.items[self.hist_index] = bytes;
        } else {
            self.history.append(self.gpa, bytes) catch {
                self.gpa.free(bytes);
                return;
            };
            self.hist_index = self.history.items.len - 1;
        }
        self.dirty = true;
    }

    fn noteEdit(self: *Editor, field: EdField) void {
        if (self.session_field == field) {
            self.replaceHistoryCurrent();
        } else {
            self.commitHistory();
            self.session_field = field;
        }
        self.dirty = true;
    }

    fn applyHistory(self: *Editor, idx: usize) void {
        if (idx >= self.history.items.len) return;
        const parsed = layout.load(self.mem(), self.history.items[idx]) catch |err| {
            self.setMsg(true, "Undo failed: {s}", .{layout.errorMessage(err)});
            return;
        };
        self.layout = parsed;
        self.hist_index = idx;
        self.dirty = true;
        self.active = .none;
        self.session_field = .none;
        self.picker.open = false;
        self.drag = .none;
        if (self.selected_id != 0 and self.layout.findWidget(self.selected_id) == null) self.selected_id = 0;
    }

    fn undo(self: *Editor) void {
        if (self.hist_index > 0) {
            self.applyHistory(self.hist_index - 1);
            self.setMsg(false, "Undo", .{});
        } else {
            self.setMsg(false, "Nothing to undo", .{});
        }
    }

    fn redo(self: *Editor) void {
        if (self.hist_index + 1 < self.history.items.len) {
            self.applyHistory(self.hist_index + 1);
            self.setMsg(false, "Redo", .{});
        } else {
            self.setMsg(false, "Nothing to redo", .{});
        }
    }

    fn validLayoutId(id: []const u8) bool {
        if (id.len == 0 or id.len > 64) return false;
        if (std.mem.eql(u8, id, ".") or std.mem.eql(u8, id, "..")) return false;
        for (id) |c| {
            switch (c) {
                '/', '\\', ':', '"', '*', '?', '<', '>', '|' => return false,
                else => {},
            }
        }
        return true;
    }

    fn openLayoutSpec(self: *Editor, spec: []const u8) bool {
        const loaded = loadLayoutSpec(self.store, self.mem(), spec) catch |err| {
            self.setMsg(true, "Open failed: {s}", .{layout.errorMessage(err)});
            return false;
        };
        self.layout = loaded;
        if (self.layout.id.len == 0) {
            self.layout.id = self.mem().dupe(u8, "untitled") catch "untitled";
        }
        if (self.layout.name.len == 0) self.layout.name = self.layout.id;
        self.resetHistory();
        self.dirty = false;
        self.selected_id = 0;
        self.active = .none;
        self.session_field = .none;
        self.picker.open = false;
        self.drag = .none;
        self.inspector_scroll = 0;
        self.inspector_content = 0;
        self.fit_pending = true;
        self.refreshLayouts();
        self.setMsg(false, "Opened {s}", .{self.layout.id});
        return true;
    }

    fn saveLayout(self: *Editor) bool {
        if (layout.validate(self.layout)) |_| {} else |err| {
            self.setMsg(true, "{s}", .{layout.errorMessage(err)});
            return false;
        }
        const trimmed = std.mem.trim(u8, self.layout.id, " \t\r\n");
        if (!validLayoutId(trimmed)) {
            self.setMsg(true, "Layout id must be a simple name (no slashes or reserved characters).", .{});
            return false;
        }
        if (!std.mem.eql(u8, trimmed, self.layout.id)) {
            self.layout.id = self.mem().dupe(u8, trimmed) catch trimmed;
        }
        const rel = std.fmt.allocPrint(self.gpa, "layouts/{s}{s}", .{ self.layout.id, layout.file_suffix }) catch {
            self.setMsg(true, "Out of memory", .{});
            return false;
        };
        defer self.gpa.free(rel);
        const bytes = layout.save(self.gpa, &self.layout) catch |err| {
            self.setMsg(true, "Save failed: {s}", .{@errorName(err)});
            return false;
        };
        defer self.gpa.free(bytes);
        self.store.writeAtomic(rel, bytes) catch |err| {
            self.setMsg(true, "Save failed: {s}", .{@errorName(err)});
            return false;
        };
        self.dirty = false;
        self.refreshLayouts();
        self.setMsg(false, "Saved data/{s}", .{rel});
        return true;
    }

    fn newLayout(self: *Editor) void {
        self.active = .none;
        self.session_field = .none;
        self.picker.open = false;
        var n: usize = 1;
        var chosen_buf: [64]u8 = undefined;
        while (n < 1000) : (n += 1) {
            const cand = if (n == 1)
                "new-layout"
            else
                fmtZ(&chosen_buf, "new-layout-{d}", .{n});
            const rel = std.fmt.allocPrint(self.gpa, "layouts/{s}{s}", .{ cand, layout.file_suffix }) catch break;
            defer self.gpa.free(rel);
            if (self.store.exists(rel)) continue;
            const id = self.mem().dupe(u8, cand) catch "new-layout";
            const name = self.mem().dupe(u8, "New Layout") catch id;
            self.layout = .{
                .schema = layout.schema_version,
                .id = id,
                .name = name,
                .width = 1024,
                .height = 600,
                .background = "#000000",
                .scale = .fit,
                .widgets = &.{},
            };
            break;
        }
        self.resetHistory();
        self.dirty = true;
        self.selected_id = 0;
        self.drag = .none;
        self.inspector_scroll = 0;
        self.fit_pending = true;
        self.refreshLayouts();
        self.setMsg(false, "New layout created (not saved yet)", .{});
    }

    fn addWidget(self: *Editor, kind: layout.Kind) void {
        var w = layout.Widget.defaults(kind);
        w.id = self.layout.nextId();
        const reg = edRegions();
        const center_screen = rl.Vector2{
            .x = reg.canvas.x + reg.canvas.width * 0.5,
            .y = reg.canvas.y + reg.canvas.height * 0.5,
        };
        const wc = self.toWorld(reg.canvas, center_screen);
        const off = @as(f32, @floatFromInt((self.layout.widgets.len % 5) * 14)) - 28.0;
        var nx = wc.x - w.w * 0.5 + off;
        var ny = wc.y - w.h * 0.5 + off;
        if (self.snap) {
            nx = @round(nx / self.grid_size) * self.grid_size;
            ny = @round(ny / self.grid_size) * self.grid_size;
        }
        w.x = nx;
        w.y = ny;
        _ = self.layout.add(self.mem(), w) catch {
            self.setMsg(true, "Could not add widget", .{});
            return;
        };
        self.selected_id = w.id;
        self.inspector_tab = 0;
        self.active = .none;
        self.session_field = .none;
        self.commitHistory();
        self.setMsg(false, "Added {s} (#{d})", .{ kind.label(), w.id });
    }

    fn duplicateSelected(self: *Editor) void {
        var idx: usize = 0;
        var found = false;
        for (self.layout.widgets, 0..) |w, i| {
            if (w.id == self.selected_id) {
                idx = i;
                found = true;
                break;
            }
        }
        if (!found) return;
        var copy = self.layout.widgets[idx];
        copy.id = self.layout.nextId();
        copy.x += 16;
        copy.y += 16;
        _ = self.layout.add(self.mem(), copy) catch {
            self.setMsg(true, "Could not duplicate widget", .{});
            return;
        };
        self.selected_id = copy.id;
        self.active = .none;
        self.session_field = .none;
        self.commitHistory();
        self.setMsg(false, "Duplicated widget #{d}", .{copy.id});
    }

    fn deleteSelected(self: *Editor) void {
        if (self.selected_id == 0) return;
        const id = self.selected_id;
        self.selected_id = 0;
        self.active = .none;
        self.session_field = .none;
        self.layout.remove(id);
        self.commitHistory();
        self.setMsg(false, "Deleted widget #{d}", .{id});
    }

    fn reorderSelected(self: *Editor, delta: i32) void {
        if (self.selected_id == 0) return;
        self.layout.moveZ(self.selected_id, delta);
        self.commitHistory();
        self.setMsg(false, "Moved widget {s} in draw order", .{if (delta > 0) "up" else "down"});
    }

    fn nudgeSelected(self: *Editor, dx: f32, dy: f32) void {
        const w = self.selectedWidget() orelse return;
        w.x += dx;
        w.y += dy;
        self.commitHistory();
    }

    fn alignSelected(self: *Editor, action: AlignAction) void {
        const w = self.selectedWidget() orelse return;
        var nx = w.x;
        var ny = w.y;
        switch (action) {
            .left => nx = 0,
            .center_h => nx = (self.layout.width - w.w) * 0.5,
            .right => nx = self.layout.width - w.w,
            .top => ny = 0,
            .center_v => ny = (self.layout.height - w.h) * 0.5,
            .bottom => ny = self.layout.height - w.h,
        }
        if (nx == w.x and ny == w.y) return;
        w.x = nx;
        w.y = ny;
        self.commitHistory();
        self.setMsg(false, "Aligned widget ({s})", .{switch (action) {
            .left => "left",
            .center_h => "center H",
            .right => "right",
            .top => "top",
            .center_v => "center V",
            .bottom => "bottom",
        }});
    }

    // -----------------------------------------------------------------------
    // Coordinates
    // -----------------------------------------------------------------------

    fn toWorld(self: *Editor, canvas: rl.Rectangle, screen: rl.Vector2) rl.Vector2 {
        return .{
            .x = (screen.x - canvas.x - self.pan.x) / self.zoom,
            .y = (screen.y - canvas.y - self.pan.y) / self.zoom,
        };
    }

    fn toScreen(self: *Editor, canvas: rl.Rectangle, world: rl.Vector2) rl.Vector2 {
        return .{
            .x = canvas.x + self.pan.x + world.x * self.zoom,
            .y = canvas.y + self.pan.y + world.y * self.zoom,
        };
    }

    fn widgetScreenRect(self: *Editor, canvas: rl.Rectangle, w: *const layout.Widget) rl.Rectangle {
        const p = self.toScreen(canvas, .{ .x = w.x, .y = w.y });
        return rect(p.x, p.y, w.w * self.zoom, w.h * self.zoom);
    }

    // -----------------------------------------------------------------------
    // Text and number inputs
    // -----------------------------------------------------------------------

    fn inputText(self: *Editor, field: EdField, bounds: rl.Rectangle, current: []const u8) ?[]const u8 {
        if (self.active == field) {
            self.active_bounds = bounds;
            const res = textField(&self.active, field, bounds, &self.edit_buf);
            if (res == .stopped) self.session_field = .none;
            const val = bufStr(&self.edit_buf);
            if (!std.mem.eql(u8, current, val)) return val;
            return null;
        }
        var tmp: [512]u8 = undefined;
        setBuf(&tmp, current);
        const res = textField(&self.active, field, bounds, &tmp);
        if (res == .started) {
            self.active_bounds = bounds;
            setBuf(&self.edit_buf, current);
            self.session_field = .none;
        }
        return null;
    }

    fn inputTextApply(self: *Editor, field: EdField, bounds: rl.Rectangle, target: *[]const u8) bool {
        const cur = target.*;
        if (self.inputText(field, bounds, cur)) |val| {
            const dup = self.mem().dupe(u8, val) catch return false;
            target.* = dup;
            self.noteEdit(field);
            return true;
        }
        return false;
    }

    fn formatNumber(buf: []u8, v: f32) []const u8 {
        if (!std.math.isFinite(v)) return "0";
        const s = std.fmt.bufPrint(buf, "{d:.3}", .{v}) catch return "0";
        var out = s;
        while (out.len > 0 and out[out.len - 1] == '0') out = out[0 .. out.len - 1];
        if (out.len > 0 and out[out.len - 1] == '.') out = out[0 .. out.len - 1];
        if (out.len == 0 or std.mem.eql(u8, out, "-0")) return "0";
        return out;
    }

    fn inputNumber(self: *Editor, field: EdField, bounds: rl.Rectangle, current: f32, min: f32, max: f32) ?f32 {
        if (self.active == field) {
            self.active_bounds = bounds;
            const res = textField(&self.active, field, bounds, &self.edit_buf);
            if (res == .stopped) self.session_field = .none;
            const txt = std.mem.trim(u8, bufStr(&self.edit_buf), " \t\r\n");
            if (txt.len == 0) return null;
            const parsed = std.fmt.parseFloat(f32, txt) catch return null;
            if (!std.math.isFinite(parsed)) return null;
            const clamped = std.math.clamp(parsed, min, max);
            if (@abs(clamped - current) > 0.0005) return clamped;
            return null;
        }
        var tmp: [512]u8 = undefined;
        var nbuf: [64]u8 = undefined;
        setBuf(&tmp, formatNumber(&nbuf, current));
        const res = textField(&self.active, field, bounds, &tmp);
        if (res == .started) {
            self.active_bounds = bounds;
            setBuf(&self.edit_buf, formatNumber(&nbuf, current));
            self.session_field = .none;
        }
        return null;
    }

    fn inputNumApply(self: *Editor, field: EdField, bounds: rl.Rectangle, target: *f32, min: f32, max: f32) bool {
        if (self.inputNumber(field, bounds, target.*, min, max)) |nv| {
            target.* = nv;
            self.noteEdit(field);
            return true;
        }
        return false;
    }

    fn inputNumToInt(self: *Editor, field: EdField, bounds: rl.Rectangle, current: i32, min: i32, max: i32) ?i32 {
        const curf: f32 = @floatFromInt(current);
        const nv = self.inputNumber(field, bounds, curf, @floatFromInt(min), @floatFromInt(max)) orelse return null;
        const out: i32 = @intFromFloat(@round(nv));
        return std.math.clamp(out, min, max);
    }

    fn setU8Field(self: *Editor, field: EdField, target: *u8, x: f32, y: f32, wd: f32, yp: *f32, label_txt: []const u8, min: i32, max: i32) void {
        drawTextF(label_txt, x, y + 6, 13, col_muted);
        const bounds = rect(x + 44, y, wd - 44, 26);
        if (self.inputNumToInt(field, bounds, @intCast(target.*), min, max)) |ni| {
            const nu: u8 = @intCast(ni);
            if (nu != target.*) {
                target.* = nu;
                self.noteEdit(field);
            }
        }
        _ = yp;
    }

    /// Indices are 0-based; caller adds the starting offset y.
    fn setNumericList(self: *Editor, field: EdField, target: *u16, x: f32, y: f32, wd: f32, label_txt: []const u8, min: i32, max: i32) void {
        drawTextF(label_txt, x, y + 6, 13, col_muted);
        const bounds = rect(x + 44, y, wd - 44, 26);
        if (self.inputNumToInt(field, bounds, @intCast(target.*), min, max)) |ni| {
            const nu: u16 = @intCast(ni);
            if (nu != target.*) {
                target.* = nu;
                self.noteEdit(field);
            }
        }
    }

    fn inputNumU32(self: *Editor, field: EdField, bounds: rl.Rectangle, current: u32, min: i32, max: i32) ?u32 {
        const out = self.inputNumToInt(field, bounds, @intCast(@min(current, @as(u32, 2_000_000_000))), min, max) orelse return null;
        return @intCast(out);
    }

    fn checkRow(self: *Editor, bounds: rl.Rectangle, label_txt: []const u8, target: *bool, tip_txt: []const u8) void {
        tip(bounds, tip_txt);
        if (toggleSwitchZ(bounds, label_txt, target.*)) {
            target.* = !target.*;
            self.session_field = .none;
            self.commitHistory();
        }
    }

    // -----------------------------------------------------------------------
    // Pickers
    // -----------------------------------------------------------------------

    fn openPicker(self: *Editor, kind: PickerKind, anchor: rl.Rectangle) void {
        self.active = .none;
        self.session_field = .none;
        self.picker = .{
            .kind = kind,
            .open = true,
            .fresh = true,
            .scroll = 0,
            .query_len = 0,
            .match_count = 0,
            .sel = 0,
            .anchor = anchor,
        };
        self.picker.query[0] = 0;
        self.filterPicker();
        // Highlight the current value if it survived the (empty) filter.
        const cur = self.pickerCurrent();
        for (self.picker.matches[0..self.picker.match_count], 0..) |idx, i| {
            if (idx == cur) {
                self.picker.sel = i;
                break;
            }
        }
    }

    fn pickerTitle(kind: PickerKind) []const u8 {
        return switch (kind) {
            .channel => "Telemetry channel",
            .channel2 => "Trigger (active) channel",
            .corner => "Tyre corner",
            .@"align" => "Horizontal alignment",
            .valign => "Vertical alignment",
            .shape => "Widget shape",
            .orientation => "Orientation",
            .edge => "Accent edge",
            .unsupported => "When channel is unavailable",
            .scale => "Scaling mode",
            .layout => "Open layout",
            .import_layout => "Import layout base",
            .image_off => "Off image",
            .image_on => "On image (trigger active)",
            .none => "",
        };
    }

    fn pickerCount(self: *Editor) usize {
        return switch (self.picker.kind) {
            .none => 0,
            .channel, .channel2 => @typeInfo(tel.Channel).@"enum".field_names.len,
            .corner => 4,
            .@"align" => 3,
            .valign => 3,
            .shape => 3,
            .orientation => 2,
            .edge => 4,
            .unsupported => 3,
            .scale => 2,
            .layout => self.layouts.len,
            .import_layout => self.layouts.len,
            .image_off, .image_on => self.images.len + 1,
        };
    }

    fn pickerOption(self: *Editor, idx: usize, buf: []u8) []const u8 {
        _ = buf;
        return switch (self.picker.kind) {
            .none => "",
            .channel, .channel2 => blk: {
                const ch: tel.Channel = @enumFromInt(idx);
                break :blk ch.label();
            },
            .corner => blk: {
                const c: tel.Corner = @enumFromInt(idx);
                break :blk c.label();
            },
            .@"align" => @tagName(@as(layout.Align, @enumFromInt(idx))),
            .valign => @tagName(@as(layout.VAlign, @enumFromInt(idx))),
            .shape => @tagName(@as(layout.Shape, @enumFromInt(idx))),
            .orientation => @tagName(@as(layout.Orientation, @enumFromInt(idx))),
            .edge => @tagName(@as(layout.Edge, @enumFromInt(idx))),
            .unsupported => @tagName(@as(layout.Unsupported, @enumFromInt(idx))),
            .scale => @tagName(@as(layout.Scale, @enumFromInt(idx))),
            .layout, .import_layout => if (idx < self.layouts.len) self.layouts[idx] else "",
            .image_off, .image_on => blk: {
                if (idx == 0) break :blk "(none)";
                const n = idx - 1;
                break :blk if (n < self.images.len) self.images[n] else "";
            },
        };
    }

    fn pickerCurrent(self: *Editor) usize {
        return switch (self.picker.kind) {
            .none => 0,
            .channel => if (self.selectedWidget()) |w| @intFromEnum(w.channel) else 0,
            .channel2 => if (self.selectedWidget()) |w| @intFromEnum(w.channel2) else 0,
            .corner => if (self.selectedWidget()) |w| @intFromEnum(w.corner) else 0,
            .@"align" => if (self.selectedWidget()) |w| @intFromEnum(w.@"align") else 0,
            .valign => if (self.selectedWidget()) |w| @intFromEnum(w.valign) else 0,
            .shape => if (self.selectedWidget()) |w| @intFromEnum(w.shape) else 0,
            .orientation => if (self.selectedWidget()) |w| @intFromEnum(w.orientation) else 0,
            .edge => if (self.selectedWidget()) |w| @intFromEnum(w.edge) else 0,
            .unsupported => if (self.selectedWidget()) |w| @intFromEnum(w.unsupported) else 0,
            .scale => @intFromEnum(self.layout.scale),
            .layout => blk: {
                for (self.layouts, 0..) |name, i| {
                    if (std.mem.eql(u8, name, self.layout.id)) break :blk i;
                }
                break :blk 0;
            },
            .import_layout => 0,
            .image_off, .image_on => blk: {
                const w = self.selectedWidget() orelse break :blk 0;
                const cur = if (self.picker.kind == .image_off) w.image_off else w.image_on;
                if (cur.len == 0) break :blk 0;
                for (self.images, 0..) |name, i| {
                    if (std.mem.eql(u8, name, cur)) break :blk i + 1;
                }
                break :blk 0;
            },
        };
    }

    fn pickerLabel(self: *Editor, kind: PickerKind, buf: []u8) []const u8 {
        const old = self.picker.kind;
        self.picker.kind = kind;
        const idx = self.pickerCurrent();
        const out = self.pickerOption(idx, buf);
        self.picker.kind = old;
        if (kind == .image_off or kind == .image_on) {
            if (idx > 0) {
                if (std.mem.lastIndexOfScalar(u8, out, '/')) |p| {
                    if (p + 1 < out.len) return out[p + 1 ..];
                }
            }
        }
        return out;
    }

    fn ciContains(hay: []const u8, needle: []const u8) bool {
        if (needle.len == 0) return true;
        if (needle.len > hay.len) return false;
        var i: usize = 0;
        while (i + needle.len <= hay.len) : (i += 1) {
            var ok = true;
            for (needle, 0..) |nc, j| {
                const hc = std.ascii.toLower(hay[i + j]);
                const qc = std.ascii.toLower(nc);
                if (hc != qc) {
                    ok = false;
                    break;
                }
            }
            if (ok) return true;
        }
        return false;
    }

    fn filterPicker(self: *Editor) void {
        const count = self.pickerCount();
        const q = bufStr(&self.picker.query);
        var n: usize = 0;
        var idx: usize = 0;
        while (idx < count and n < self.picker.matches.len) : (idx += 1) {
            var obuf: [128]u8 = undefined;
            const label = self.pickerOption(idx, &obuf);
            var keep = ciContains(label, q);
            if (!keep and (self.picker.kind == .channel or self.picker.kind == .channel2)) {
                const ch: tel.Channel = @enumFromInt(idx);
                keep = ciContains(ch.name(), q);
            }
            if (keep) {
                self.picker.matches[n] = idx;
                n += 1;
            }
        }
        self.picker.match_count = n;
        if (self.picker.sel >= n) self.picker.sel = 0;
        self.picker.scroll = 0;
    }

    fn pickerSelect(self: *Editor, idx: usize) void {
        const kind = self.picker.kind;
        self.picker.open = false;
        self.active = .none;
        self.session_field = .none;
        switch (kind) {
            .layout => {
                if (idx < self.layouts.len) _ = self.openLayoutSpec(self.layouts[idx]);
                return;
            },
            .import_layout => {
                if (idx < self.layouts.len) {
                    const base_path = self.layouts[idx];
                    const base = loadLayoutSpec(self.store, self.mem(), base_path) catch return;
                    self.layout.widgets = base.widgets;
                    self.layout.background = base.background;
                    self.layout.scale = base.scale;
                    self.commitHistory();
                }
                return;
            },
            .scale => {
                const v: layout.Scale = @enumFromInt(idx);
                if (v != self.layout.scale) {
                    self.layout.scale = v;
                    self.commitHistory();
                }
                return;
            },
            .image_off, .image_on => {
                const w = self.selectedWidget() orelse return;
                const chosen: []const u8 = if (idx == 0) "" else if (idx - 1 < self.images.len) self.images[idx - 1] else "";
                const dup = self.mem().dupe(u8, chosen) catch return;
                if (kind == .image_off) {
                    if (!std.mem.eql(u8, w.image_off, dup)) {
                        w.image_off = dup;
                        self.commitHistory();
                    }
                } else {
                    if (!std.mem.eql(u8, w.image_on, dup)) {
                        w.image_on = dup;
                        self.commitHistory();
                    }
                }
                return;
            },
            else => {},
        }
        const w = self.selectedWidget() orelse return;
        switch (kind) {
            .channel => {
                const v: tel.Channel = @enumFromInt(idx);
                if (v != w.channel) {
                    w.channel = v;
                    self.commitHistory();
                }
            },
            .channel2 => {
                const v: tel.Channel = @enumFromInt(idx);
                if (v != w.channel2) {
                    w.channel2 = v;
                    self.commitHistory();
                }
            },
            .corner => {
                const v: tel.Corner = @enumFromInt(idx);
                if (v != w.corner) {
                    w.corner = v;
                    self.commitHistory();
                }
            },
            .@"align" => {
                const v: layout.Align = @enumFromInt(idx);
                if (v != w.@"align") {
                    w.@"align" = v;
                    self.commitHistory();
                }
            },
            .valign => {
                const v: layout.VAlign = @enumFromInt(idx);
                if (v != w.valign) {
                    w.valign = v;
                    self.commitHistory();
                }
            },
            .shape => {
                const v: layout.Shape = @enumFromInt(idx);
                if (v != w.shape) {
                    w.shape = v;
                    self.commitHistory();
                }
            },
            .orientation => {
                const v: layout.Orientation = @enumFromInt(idx);
                if (v != w.orientation) {
                    w.orientation = v;
                    self.commitHistory();
                }
            },
            .edge => {
                const v: layout.Edge = @enumFromInt(idx);
                if (v != w.edge) {
                    w.edge = v;
                    self.commitHistory();
                }
            },
            .unsupported => {
                const v: layout.Unsupported = @enumFromInt(idx);
                if (v != w.unsupported) {
                    w.unsupported = v;
                    self.commitHistory();
                }
            },
            .none, .layout, .import_layout, .scale, .image_off, .image_on => {},
        }
    }

    fn pickerInput(self: *Editor) void {
        var changed = false;
        var ch = rl.getCharPressed();
        while (ch > 0) : (ch = rl.getCharPressed()) {
            if (ch >= 32 and ch <= 126 and self.picker.query_len + 1 < self.picker.query.len) {
                self.picker.query[self.picker.query_len] = @intCast(ch);
                self.picker.query_len += 1;
                self.picker.query[self.picker.query_len] = 0;
                changed = true;
            }
        }
        if (rl.isKeyPressed(.backspace) and self.picker.query_len > 0) {
            self.picker.query_len -= 1;
            self.picker.query[self.picker.query_len] = 0;
            changed = true;
        }
        if (changed) {
            self.filterPicker();
            self.picker.sel = 0;
            return;
        }
        const n = self.picker.match_count;
        if (n == 0) return;
        if (rl.isKeyPressed(.down)) {
            self.picker.sel = (self.picker.sel + 1) % n;
        } else if (rl.isKeyPressed(.up)) {
            self.picker.sel = if (self.picker.sel == 0) n - 1 else self.picker.sel - 1;
        } else if (rl.isKeyPressed(.enter) or rl.isKeyPressed(.kp_enter)) {
            if (self.picker.sel < n) self.pickerSelect(self.picker.matches[self.picker.sel]);
        }
    }

    fn drawPicker(self: *Editor) void {
        const sw: f32 = @floatFromInt(rl.getScreenWidth());
        const sh: f32 = @floatFromInt(rl.getScreenHeight());
        const kind = self.picker.kind;
        const fresh = self.picker.fresh;
        self.picker.fresh = false;
        if (!fresh) self.pickerInput();
        if (!self.picker.open) return;

        const match_count = self.picker.match_count;
        const two_col = kind == .channel or kind == .channel2 or kind == .image_off or kind == .image_on;
        const cols: usize = if (two_col) 2 else 1;
        const row_h: f32 = 28;
        const rows_per_col = if (match_count == 0) 1 else (match_count + cols - 1) / cols;
        const col_w: f32 = if (cols == 2) 230.0 else 300.0;
        const pw: f32 = @max(self.picker.anchor.width, col_w * @as(f32, @floatFromInt(cols)) + 16.0);
        const max_list_h: f32 = 360.0;
        const total_list_h = @as(f32, @floatFromInt(rows_per_col)) * row_h;
        const list_h = @min(@max(34.0, total_list_h), max_list_h);
        const ph: f32 = list_h + 74.0;
        const px: f32 = std.math.clamp(self.picker.anchor.x, 8.0, @max(8.0, sw - pw - 8.0));
        var py: f32 = self.picker.anchor.y + self.picker.anchor.height + 4.0;
        if (py + ph > sh - 8.0) py = @max(8.0, self.picker.anchor.y - ph - 4.0);
        if (py < 8.0) py = 8.0;
        const panel = rect(px, py, pw, ph);
        const mouse = rl.getMousePosition();

        rl.drawRectangle(0, 0, @intFromFloat(sw), @intFromFloat(sh), rl.Color{ .r = 0x00, .g = 0x00, .b = 0x00, .a = 90 });
        rl.drawRectangleRec(panel, col_panel);
        rl.drawRectangleLinesEx(panel, 1, col_accent);

        // Search field.
        const search = rect(px + 8, py + 8, pw - 16, 28);
        rl.drawRectangleRec(search, rl.Color{ .r = 0x0b, .g = 0x0e, .b = 0x14, .a = 255 });
        rl.drawRectangleLinesEx(search, 1, col_accent);
        const q = bufStr(&self.picker.query);
        if (q.len == 0) {
            drawTextF("Search...", search.x + 8, search.y + 5, 15, col_muted);
        } else {
            drawTextF(q, search.x + 8, search.y + 5, 15, col_text);
        }
        if (@mod(rl.getTime() * 2.0, 1.0) < 0.55) {
            const cx = search.x + 8 + textWidth(q, 15) + 1;
            rl.drawRectangleRec(rect(cx, search.y + 5, 2, 18), col_accent);
        }
        drawTextF(pickerTitle(kind), px + 10, py + 40, 12, col_muted);

        const list_rect = rect(px + 8, py + 58, pw - 16, list_h);
        const max_scroll = @max(0.0, total_list_h - list_h);
        if (rl.checkCollisionPointRec(mouse, panel) and !rl.checkCollisionPointRec(mouse, search)) {
            self.picker.scroll = std.math.clamp(self.picker.scroll - rl.getMouseWheelMove() * row_h * 2.0, 0, max_scroll);
        }
        // Keep the keyboard cursor row visible.
        if (match_count > 0) {
            const srow: usize = if (cols == 2) self.picker.sel % rows_per_col else self.picker.sel;
            const top = @as(f32, @floatFromInt(srow)) * row_h;
            const bottom = top + row_h;
            if (top < self.picker.scroll) self.picker.scroll = top;
            if (bottom > self.picker.scroll + list_h) self.picker.scroll = bottom - list_h;
        }

        var clicked: ?usize = null;
        const cur = self.pickerCurrent();
        const list_x = list_rect.x;
        const cell_col_w = (pw - 16.0) / @as(f32, @floatFromInt(cols));
        if (match_count == 0) {
            drawTextF("No matches", list_rect.x + 8, list_rect.y + 6, 15, col_muted);
        }
        rl.beginScissorMode(@intFromFloat(list_rect.x), @intFromFloat(list_rect.y), @intFromFloat(list_rect.width), @intFromFloat(list_rect.height));
        var mi: usize = 0;
        while (mi < match_count) : (mi += 1) {
            const col: usize = if (cols == 2) mi / rows_per_col else 0;
            const row: usize = if (cols == 2) mi % rows_per_col else mi;
            const iy = list_rect.y + @as(f32, @floatFromInt(row)) * row_h - self.picker.scroll;
            if (iy + row_h < list_rect.y or iy > list_rect.y + list_rect.height) continue;
            const ir = rect(list_x + @as(f32, @floatFromInt(col)) * cell_col_w, iy, cell_col_w - 4.0, row_h - 2.0);
            const hover = rl.checkCollisionPointRec(mouse, ir);
            const orig = self.picker.matches[mi];
            if (mi == self.picker.sel) {
                rl.drawRectangleRec(ir, rl.Color{ .r = 0x23, .g = 0x2c, .b = 0x3e, .a = 255 });
            } else if (hover) {
                rl.drawRectangleRec(ir, rl.Color{ .r = 0x1b, .g = 0x20, .b = 0x2b, .a = 255 });
            }
            var obuf: [128]u8 = undefined;
            const os = self.pickerOption(orig, &obuf);
            drawTextF(os, ir.x + 8, ir.y + 5, 15, if (orig == cur) col_accent else col_text);
            if (orig == cur) rl.drawCircleV(.{ .x = ir.x + 4, .y = ir.y + ir.height * 0.5 }, 2.5, col_accent);
            if (!fresh and hover and rl.isMouseButtonPressed(.left)) clicked = orig;
        }
        rl.endScissorMode();

        if (clicked) |ci| {
            self.pickerSelect(ci);
            return;
        }
        if (!fresh and rl.isMouseButtonPressed(.left) and !rl.checkCollisionPointRec(mouse, panel)) {
            self.picker.open = false;
        }
    }

    // -----------------------------------------------------------------------
    // Input handling
    // -----------------------------------------------------------------------

    fn handleShortcuts(self: *Editor) void {
        if (self.file_open) {
            if (rl.isKeyPressed(.escape)) {
                self.file_open = false;
                self.file_field = .none;
            }
            return;
        }
        if (self.cp.open) {
            if (rl.isKeyPressed(.escape)) {
                self.cp.close();
                self.color_field = .none;
            }
            return;
        }
        if (self.picker.open) {
            if (rl.isKeyPressed(.escape)) self.picker.open = false;
            return;
        }
        if (self.active != .none) {
            if (rl.isKeyPressed(.escape)) {
                self.active = .none;
                self.session_field = .none;
            }
            return;
        }
        const ctrl = rl.isKeyDown(.left_control) or rl.isKeyDown(.right_control);
        const shift = rl.isKeyDown(.left_shift) or rl.isKeyDown(.right_shift);
        if (ctrl) {
            if (rl.isKeyPressed(.s)) {
                _ = self.saveLayout();
            } else if (rl.isKeyPressed(.z)) {
                if (shift) self.redo() else self.undo();
            } else if (rl.isKeyPressed(.y)) {
                self.redo();
            } else if (rl.isKeyPressed(.d)) {
                self.duplicateSelected();
            } else if (rl.isKeyPressed(.n)) {
                self.newLayout();
            }
            return;
        }
        if (rl.isKeyPressed(.escape)) {
            self.selected_id = 0;
            self.drag = .none;
            self.drag_changed = false;
            return;
        }
        if (rl.isKeyPressed(.delete) or rl.isKeyPressed(.backspace)) {
            self.deleteSelected();
            return;
        }
        if (rl.isKeyPressed(.g)) {
            self.grid = !self.grid;
            return;
        }
        if (rl.isKeyPressed(.p)) {
            self.preview = !self.preview;
            return;
        }
        if (rl.isKeyPressed(.n)) {
            self.snap = !self.snap;
            return;
        }
        if (rl.isKeyPressed(.left_bracket)) {
            self.reorderSelected(-1);
            return;
        }
        if (rl.isKeyPressed(.right_bracket)) {
            self.reorderSelected(1);
            return;
        }
        if (self.selected_id != 0) {
            const step: f32 = if (shift) 10.0 else 1.0;
            if (rl.isKeyPressed(.left)) {
                self.nudgeSelected(-step, 0);
            } else if (rl.isKeyPressed(.right)) {
                self.nudgeSelected(step, 0);
            } else if (rl.isKeyPressed(.up)) {
                self.nudgeSelected(0, -step);
            } else if (rl.isKeyPressed(.down)) {
                self.nudgeSelected(0, step);
            }
        }
    }

    fn handleCanvasInput(self: *Editor, canvas: rl.Rectangle) void {
        const mouse = rl.getMousePosition();
        const in_canvas = rl.checkCollisionPointRec(mouse, canvas);
        const shift = rl.isKeyDown(.left_shift) or rl.isKeyDown(.right_shift);

        // Zoom around the cursor.
        if (in_canvas and self.active == .none) {
            const wheel = rl.getMouseWheelMove();
            if (wheel != 0) {
                const before = self.toWorld(canvas, mouse);
                const nz = std.math.clamp(self.zoom * (1.0 + wheel * 0.12), 0.15, 5.0);
                self.zoom = nz;
                self.pan.x = (mouse.x - canvas.x) - before.x * self.zoom;
                self.pan.y = (mouse.y - canvas.y) - before.y * self.zoom;
            }
            if (rl.isMouseButtonDown(.middle)) {
                const d = rl.getMouseDelta();
                self.pan.x += d.x;
                self.pan.y += d.y;
            }
        }

        // Start a move/resize or change selection.
        if (self.active == .none and rl.isMouseButtonPressed(.left) and in_canvas) {
            const world = self.toWorld(canvas, mouse);
            var started = false;
            if (self.selectedWidget()) |sw| {
                const sr = self.widgetScreenRect(canvas, sw);
                const pts = [_]struct { mode: DragMode, p: rl.Vector2 }{
                    .{ .mode = .resize_tl, .p = .{ .x = sr.x, .y = sr.y } },
                    .{ .mode = .resize_tr, .p = .{ .x = sr.x + sr.width, .y = sr.y } },
                    .{ .mode = .resize_bl, .p = .{ .x = sr.x, .y = sr.y + sr.height } },
                    .{ .mode = .resize_br, .p = .{ .x = sr.x + sr.width, .y = sr.y + sr.height } },
                };
                for (pts) |pt| {
                    if (@abs(mouse.x - pt.p.x) <= 7.0 and @abs(mouse.y - pt.p.y) <= 7.0) {
                        self.drag = pt.mode;
                        self.drag_start_mouse = world;
                        self.drag_start_rect = .{ .x = sw.x, .y = sw.y, .w = sw.w, .h = sw.h };
                        self.drag_changed = false;
                        started = true;
                        break;
                    }
                }
            }
            if (!started) {
                var hit_id: u32 = 0;
                var i = self.layout.widgets.len;
                while (i > 0) {
                    i -= 1;
                    const w = &self.layout.widgets[i];
                    if (w.contains(world.x, world.y)) {
                        hit_id = w.id;
                        break;
                    }
                }
                if (hit_id != 0) {
                    if (self.selected_id != hit_id) {
                        self.selected_id = hit_id;
                        self.session_field = .none;
                    }
                    if (self.layout.findWidget(hit_id)) |w| {
                        self.drag = .move;
                        self.drag_start_mouse = world;
                        self.drag_start_rect = .{ .x = w.x, .y = w.y, .w = w.w, .h = w.h };
                        self.drag_changed = false;
                    }
                } else {
                    self.selected_id = 0;
                    self.drag = .none;
                    self.drag_changed = false;
                }
            }
        }

        // Continue moving/resizing.
        if (self.drag != .none and rl.isMouseButtonDown(.left) and self.selectedWidget() != null) {
            const w = self.selectedWidget().?;
            const world = self.toWorld(canvas, mouse);
            const snap_on = self.snap and !shift;
            const gs = self.grid_size;
            const r = self.drag_start_rect;
            switch (self.drag) {
                .move => {
                    var nx = r.x + (world.x - self.drag_start_mouse.x);
                    var ny = r.y + (world.y - self.drag_start_mouse.y);
                    if (snap_on) {
                        nx = @round(nx / gs) * gs;
                        ny = @round(ny / gs) * gs;
                    }
                    if (nx != w.x or ny != w.y) {
                        w.x = nx;
                        w.y = ny;
                        self.drag_changed = true;
                    }
                },
                .resize_tl, .resize_tr, .resize_bl, .resize_br => {
                    var wx = world.x;
                    var wy = world.y;
                    if (snap_on) {
                        wx = @round(wx / gs) * gs;
                        wy = @round(wy / gs) * gs;
                    }
                    const right = r.x + r.w;
                    const bottom = r.y + r.h;
                    var nx = r.x;
                    var ny = r.y;
                    var nw = r.w;
                    var nh = r.h;
                    switch (self.drag) {
                        .resize_br => {
                            nw = @max(4.0, wx - r.x);
                            nh = @max(4.0, wy - r.y);
                        },
                        .resize_tr => {
                            const cl = @max(4.0, wx - r.x);
                            const ct = @min(bottom - 4.0, wy);
                            nw = cl;
                            ny = ct;
                            nh = bottom - ct;
                        },
                        .resize_bl => {
                            const cl = @min(right - 4.0, wx);
                            const cb = @max(4.0, wy - r.y);
                            nx = cl;
                            nw = right - cl;
                            nh = cb;
                        },
                        .resize_tl => {
                            const cl = @min(right - 4.0, wx);
                            const ct = @min(bottom - 4.0, wy);
                            nx = cl;
                            ny = ct;
                            nw = right - cl;
                            nh = bottom - ct;
                        },
                        else => {},
                    }
                    if (nx != w.x or ny != w.y or nw != w.w or nh != w.h) {
                        w.x = nx;
                        w.y = ny;
                        w.w = nw;
                        w.h = nh;
                        self.drag_changed = true;
                    }
                },
                .none => {},
            }
        }

        if (self.drag != .none and rl.isMouseButtonReleased(.left)) {
            if (self.drag_changed) {
                self.session_field = .none;
                self.commitHistory();
            }
            self.drag = .none;
            self.drag_changed = false;
        }
    }

    // -----------------------------------------------------------------------
    // Frame
    // -----------------------------------------------------------------------

    fn draw(self: *Editor, tick_ms: u32) void {
        const reg = edRegions();
        const was_open = self.picker.open;
        const was_color = self.cp.open;
        const was_file = self.file_open;
        if (was_open or was_color or was_file) gui.lock();

        if (self.active != .none and rl.isMouseButtonPressed(.left)) {
            if (!rl.checkCollisionPointRec(rl.getMousePosition(), self.active_bounds)) {
                self.active = .none;
                self.session_field = .none;
            }
        }
        self.handleShortcuts();
        if (!self.picker.open) self.handleCanvasInput(reg.canvas);

        var t: tel.Telemetry = .{};
        if (self.preview) self.demo.poll(&t);
        self.rend.syncSession(t);
        const u: units.Units = .{ .system = .imperial };

        rl.beginDrawing();
        rl.clearBackground(col_bg);

        self.drawToolbar(reg);
        self.drawPalette(reg);
        self.drawCanvas(reg, &t, u, tick_ms);
        self.drawInspector(reg);
        self.drawStatusBar(reg);

        if (was_open or was_color or was_file) gui.unlock();
        if (self.picker.open) self.drawPicker();
        if (self.cp.open) self.drawColorPopup();
        if (self.file_open) self.drawFileBrowser();
        drawTip();
        rl.endDrawing();

        var tbuf: [256]u8 = undefined;
        rl.setWindowTitle(fmtZ(&tbuf, "simdash editor - {s}{s}", .{ self.layout.id, if (self.dirty) " *" else "" }));
    }

    fn drawToolbar(self: *Editor, reg: EdRegions) void {
        const y: f32 = 8;
        rl.drawRectangleRec(reg.toolbar, col_panel);
        rl.drawLineV(.{ .x = 0, .y = reg.toolbar.height }, .{ .x = reg.toolbar.width, .y = reg.toolbar.height }, col_border);
        drawTextF("Layout", 12, y + 8, 14, col_muted);
        var lbuf: [128]u8 = undefined;
        const lay_b = rect(64, y, 110, 30);
        tip(lay_b, "Open or create a layout");
        if (buttonZ(lay_b, fmtZ(&lbuf, "{s} [v]", .{self.layout.id}))) self.openPicker(.layout, lay_b);
        const new_b = rect(180, y, 52, 30);
        tip(new_b, "Create a blank layout (Ctrl+N)");
        if (buttonZ(new_b, "New")) self.newLayout();
        const import_b = rect(238, y, 62, 30);
        tip(import_b, "Import another layout as a base");
        if (buttonZ(import_b, "Import")) self.openPicker(.import_layout, import_b);
        const save_b = rect(306, y, 52, 30);
        tip(save_b, "Save current layout to data/layouts/ (Ctrl+S)");
        if (buttonZ(save_b, "Save")) _ = self.saveLayout();
        const undo_b = rect(364, y, 60, 30);
        tip(undo_b, "Undo last change (Ctrl+Z)");
        if (buttonZ(undo_b, "Undo")) self.undo();
        const redo_b = rect(430, y, 60, 30);
        tip(redo_b, "Redo last undone change (Ctrl+Y)");
        if (buttonZ(redo_b, "Redo")) self.redo();
        const prev_b = rect(496, y, 116, 30);
        tip(prev_b, "Toggle demo telemetry preview (P)");
        if (buttonZ(prev_b, if (self.preview) "Preview: ON" else "Preview: OFF")) self.preview = !self.preview;
        const grid_b = rect(618, y, 96, 30);
        tip(grid_b, "Toggle layout grid (G)");
        if (buttonZ(grid_b, if (self.grid) "Grid: ON" else "Grid: OFF")) self.grid = !self.grid;
        const snap_b = rect(720, y, 96, 30);
        tip(snap_b, "Toggle snap-to-grid (N)");
        if (buttonZ(snap_b, if (self.snap) "Snap: ON" else "Snap: OFF")) self.snap = !self.snap;
        const zoom_out_b = rect(822, y, 30, 30);
        tip(zoom_out_b, "Zoom out");
        if (buttonZ(zoom_out_b, "-")) self.zoom = std.math.clamp(self.zoom * 0.9, 0.15, 5.0);
        var zbuf: [32]u8 = undefined;
        const zoom_pct: i32 = @intFromFloat(@round(self.zoom * 100.0));
        drawTextF(fmtZ(&zbuf, "{d}%", .{zoom_pct}), 858, y + 8, 14, col_text);
        const zoom_in_b = rect(904, y, 30, 30);
        tip(zoom_in_b, "Zoom in");
        if (buttonZ(zoom_in_b, "+")) self.zoom = std.math.clamp(self.zoom * 1.1, 0.15, 5.0);
        const fit_b = rect(940, y, 46, 30);
        tip(fit_b, "Zoom to fit layout in view");
        if (buttonZ(fit_b, "Fit")) self.fit_pending = true;
        if (self.dirty) drawTextF("unsaved", 994, y + 8, 14, col_accent);
    }

    fn drawPalette(self: *Editor, reg: EdRegions) void {
        const r = reg.palette;
        rl.drawRectangleRec(r, col_panel);
        rl.drawLineV(.{ .x = r.x + r.width, .y = r.y }, .{ .x = r.x + r.width, .y = r.y + r.height }, col_border);

        const kind_count = @typeInfo(layout.Kind).@"enum".field_values.len;
        const shortcuts = [_][]const u8{
            "G  grid toggle",
            "N  snap toggle",
            "P  preview toggle",
            "Del  delete widget",
            "Ctrl+D  duplicate",
            "Ctrl+Z/Y  undo / redo",
            "Ctrl+S  save layout",
            "[ / ]  draw order",
            "Arrows  nudge (+Shift)",
            "Wheel  zoom  |  MMB pan",
        };
        const content_h: f32 = 52.0 + @as(f32, @floatFromInt(kind_count)) * 27.0 + 12.0 + 18.0 + @as(f32, @floatFromInt(shortcuts.len)) * 15.0 + 12.0;
        const max_scroll = @max(0.0, content_h - r.height);
        const mouse = rl.getMousePosition();
        if (rl.checkCollisionPointRec(mouse, r)) {
            self.palette_scroll = std.math.clamp(self.palette_scroll - rl.getMouseWheelMove() * 24.0, 0.0, max_scroll);
        }

        const header_h: f32 = 46.0;
        const clip_y = r.y + header_h;
        const clip = rect(r.x, clip_y, r.width, @max(0.0, r.height - header_h));
        rl.beginScissorMode(@intFromFloat(clip.x), @intFromFloat(clip.y), @intFromFloat(clip.width), @intFromFloat(clip.height));
        var y = r.y + 52.0 - self.palette_scroll;
        inline for (@typeInfo(layout.Kind).@"enum".field_values) |val| {
            const kind: layout.Kind = @enumFromInt(val);
            if (y + 25.0 > clip_y and y < r.y + r.height) {
                const btn_b = rect(r.x + 10, y, r.width - 20, 25);
                tip(btn_b, kindDesc(kind));
                if (buttonZ(btn_b, kind.label())) {
                    self.addWidget(kind);
                }
            }
            y += 27.0;
        }
        y += 12.0;
        if (y + 18.0 > clip_y and y < r.y + r.height) drawTextF("SHORTCUTS", r.x + 12, y, 12, col_accent);
        y += 18.0;
        for (shortcuts) |line| {
            if (y + 15.0 > clip_y and y < r.y + r.height) drawTextF(line, r.x + 12, y, 11, col_muted);
            y += 15.0;
        }
        rl.endScissorMode();

        drawTextF("WIDGETS", r.x + 12, r.y + 10, 16, col_accent);
        drawTextF(if (max_scroll > 0) "Click to add  |  scroll for more" else "Click to add to canvas", r.x + 12, r.y + 30, 12, col_muted);
        if (max_scroll > 0) {
            const frac = r.height / content_h;
            const thumb_h = @max(24.0, r.height * frac);
            const track = r.height - thumb_h;
            const off = if (max_scroll > 0) (self.palette_scroll / max_scroll) * track else 0;
            rl.drawRectangleRec(rect(r.x + r.width - 5.0, r.y + off, 3.0, thumb_h), col_border);
        }
    }

    fn drawCanvas(self: *Editor, reg: EdRegions, t: *const tel.Telemetry, u: units.Units, tick_ms: u32) void {
        const c = reg.canvas;
        if (self.fit_pending) {
            self.fit_pending = false;
            const margin: f32 = 28.0;
            const sx = (c.width - margin * 2.0) / @max(1.0, self.layout.width);
            const sy = (c.height - margin * 2.0) / @max(1.0, self.layout.height);
            self.zoom = std.math.clamp(@min(sx, sy), 0.15, 4.0);
            self.pan = .{
                .x = (c.width - self.layout.width * self.zoom) * 0.5,
                .y = (c.height - self.layout.height * self.zoom) * 0.5,
            };
        }
        rl.beginScissorMode(@intFromFloat(c.x), @intFromFloat(c.y), @intFromFloat(c.width), @intFromFloat(c.height));
        rl.drawRectangleRec(c, rl.Color{ .r = 0x09, .g = 0x0c, .b = 0x11, .a = 255 });

        const cam: rl.Camera2D = .{
            .offset = .{ .x = c.x + self.pan.x, .y = c.y + self.pan.y },
            .target = .{ .x = 0, .y = 0 },
            .rotation = 0,
            .zoom = self.zoom,
        };
        rl.beginMode2D(cam);
        const layout_rect = rect(0, 0, @max(1.0, self.layout.width), @max(1.0, self.layout.height));
        rl.drawRectangleRec(layout_rect, render.color(self.layout.background));
        if (self.grid) {
            var gs = self.grid_size;
            while (gs * self.zoom < 7.0) gs *= 2.0;
            const grid_col = rl.Color{ .r = 0x30, .g = 0x3a, .b = 0x4d, .a = 110 };
            const thick = 1.0 / self.zoom;
            var gx: f32 = gs;
            while (gx < self.layout.width) : (gx += gs) {
                rl.drawLineEx(.{ .x = gx, .y = 0 }, .{ .x = gx, .y = self.layout.height }, thick, grid_col);
            }
            var gy: f32 = gs;
            while (gy < self.layout.height) : (gy += gs) {
                rl.drawLineEx(.{ .x = 0, .y = gy }, .{ .x = self.layout.width, .y = gy }, thick, grid_col);
            }
        }
        for (self.layout.widgets) |*w| {
            self.rend.drawWidget(w, t.*, u, tick_ms);
        }
        rl.endMode2D();

        const tl = self.toScreen(c, .{ .x = 0, .y = 0 });
        const br = self.toScreen(c, .{ .x = self.layout.width, .y = self.layout.height });
        rl.drawRectangleLinesEx(rect(tl.x, tl.y, br.x - tl.x, br.y - tl.y), 1.0, col_border);

        if (self.selectedWidget()) |w| {
            const wr = self.widgetScreenRect(c, w);
            rl.drawRectangleLinesEx(wr, 1.5, col_accent);
            const hs: f32 = 5.0;
            const handles = [_]rl.Vector2{
                .{ .x = wr.x, .y = wr.y },
                .{ .x = wr.x + wr.width, .y = wr.y },
                .{ .x = wr.x, .y = wr.y + wr.height },
                .{ .x = wr.x + wr.width, .y = wr.y + wr.height },
            };
            for (handles) |p| {
                const hr = rect(p.x - hs, p.y - hs, hs * 2.0, hs * 2.0);
                rl.drawRectangleRec(hr, col_accent);
                rl.drawRectangleLinesEx(hr, 1.0, col_handle);
            }
            var tag_buf: [96]u8 = undefined;
            const tag = fmtZ(&tag_buf, "#{d} {s}", .{ w.id, w.kind.label() });
            drawTextF(tag, wr.x, @max(c.y + 2.0, wr.y - 18.0), 14, col_accent);
        }

        if (self.layout.widgets.len == 0) {
            const hint = "Add widgets from the palette on the left";
            const tw = textWidth(hint, 18);
            drawTextF(hint, c.x + (c.width - tw) * 0.5, c.y + c.height * 0.5 - 9.0, 18, col_muted);
        }
        const info = if (self.preview) "DEMO PREVIEW" else "PREVIEW OFF";
        drawTextF(info, c.x + 12, c.y + 10, 13, if (self.preview) col_good else col_muted);
        rl.endScissorMode();
    }

    fn drawStatusBar(self: *Editor, reg: EdRegions) void {
        const r = reg.status;
        rl.drawRectangleRec(r, col_panel);
        rl.drawLineV(.{ .x = 0, .y = r.y }, .{ .x = r.width, .y = r.y }, col_border);
        if (self.msg_buf[0] != 0) {
            drawTextF(bufStr(&self.msg_buf), 12, r.y + 5, 13, if (self.msg_error) col_bad else col_good);
        } else {
            drawTextF("Ready", 12, r.y + 5, 13, col_muted);
        }
        var rbuf: [256]u8 = undefined;
        var sel_txt: [96]u8 = undefined;
        if (self.selectedWidget()) |w| {
            const sel = fmtZ(&sel_txt, "Selected #{d} {s}  ({d},{d}) {d}x{d}", .{
                w.id, w.kind.label(), @as(i32, @intFromFloat(@round(w.x))), @as(i32, @intFromFloat(@round(w.y))),
                @as(i32, @intFromFloat(@round(w.w))), @as(i32, @intFromFloat(@round(w.h))),
            });
            const right = fmtZ(&rbuf, "{s}  |  Layout {d}x{d}  |  Zoom {d}%", .{
                sel, @as(i32, @intFromFloat(@round(self.layout.width))), @as(i32, @intFromFloat(@round(self.layout.height))),
                @as(i32, @intFromFloat(@round(self.zoom * 100.0))),
            });
            const tw = textWidth(right, 13);
            drawTextF(right, r.width - tw - 12, r.y + 5, 13, col_muted);
        } else {
            const right = fmtZ(&rbuf, "Layout {d}x{d}  |  Zoom {d}%  |  {d} widgets", .{
                @as(i32, @intFromFloat(@round(self.layout.width))), @as(i32, @intFromFloat(@round(self.layout.height))),
                @as(i32, @intFromFloat(@round(self.zoom * 100.0))), self.layout.widgets.len,
            });
            const tw = textWidth(right, 13);
            drawTextF(right, r.width - tw - 12, r.y + 5, 13, col_muted);
        }
    }

    fn drawInspector(self: *Editor, reg: EdRegions) void {
        const r = reg.inspector;
        rl.drawRectangleRec(r, col_panel);
        rl.drawLineV(.{ .x = r.x, .y = r.y }, .{ .x = r.x, .y = r.y + r.height }, col_border);
        const tab_w = (r.width - 32.0) / 3.0;
        const tab_y = r.y + 10.0;
        const eff_tab: i32 = if (self.selected_id == 0) 2 else self.inspector_tab;
        const labels = [_][]const u8{ "Widget", "Colors", "Layout" };
        var ti: usize = 0;
        while (ti < labels.len) : (ti += 1) {
            const tr = rect(r.x + 10.0 + @as(f32, @floatFromInt(ti)) * (tab_w + 6.0), tab_y, tab_w, 30.0);
            var tbuf: [64]u8 = undefined;
            const active = @as(i32, @intCast(ti)) == eff_tab;
            if (buttonZ(tr, fmtZ(&tbuf, "{s}{s}", .{ if (active) "* " else "", labels[ti] }))) {
                if (ti != 2 and self.selected_id == 0) {
                    self.setMsg(true, "Select a widget first.", .{});
                } else {
                    self.inspector_tab = @intCast(ti);
                }
            }
            if (active) rl.drawRectangleRec(rect(tr.x, tr.y + tr.height - 2.0, tr.width, 2.0), col_accent);
        }

        const content = rect(r.x + 8.0, r.y + 48.0, r.width - 16.0, r.height - 56.0);
        const mouse = rl.getMousePosition();
        if (rl.checkCollisionPointRec(mouse, content)) {
            self.inspector_scroll -= rl.getMouseWheelMove() * 44.0;
        }
        const max_scroll = @max(0.0, self.inspector_content - content.height);
        self.inspector_scroll = std.math.clamp(self.inspector_scroll, 0.0, max_scroll);

        rl.beginScissorMode(@intFromFloat(content.x), @intFromFloat(content.y), @intFromFloat(content.width), @intFromFloat(content.height));
        const x = content.x + 4.0;
        const wd = content.width - 8.0;
        var y: f32 = content.y - self.inspector_scroll;
        if (eff_tab == 2) {
            self.drawLayoutTab(x, &y, wd);
        } else if (self.selectedWidget()) |w| {
            if (eff_tab == 1) self.drawColorsTab(w, x, &y, wd) else self.drawWidgetTab(w, x, &y, wd);
        } else {
            self.drawLayoutTab(x, &y, wd);
        }
        self.inspector_content = (y - content.y) + self.inspector_scroll;
        rl.endScissorMode();

        if (self.inspector_content > content.height) {
            const frac = content.height / self.inspector_content;
            const thumb_h = @max(24.0, content.height * frac);
            const track = content.height - thumb_h;
            const off = if (max_scroll > 0) (self.inspector_scroll / max_scroll) * track else 0;
            rl.drawRectangleRec(rect(r.x + r.width - 6.0, content.y + off, 3.0, thumb_h), col_border);
        }
    }

    fn section(self: *Editor, x: f32, yp: *f32, wd: f32, title: []const u8) void {
        _ = self;
        drawTextF(title, x, yp.*, 13, col_accent);
        rl.drawLineV(.{ .x = x, .y = yp.* + 18.0 }, .{ .x = x + wd, .y = yp.* + 18.0 }, col_border);
        yp.* += 24.0;
    }

    fn numCell(self: *Editor, field: EdField, x: f32, y: f32, w: f32, label_txt: []const u8, target: *f32, min: f32, max: f32, tip_txt: []const u8) void {
        const bounds = rect(x + 92.0, y, w - 92.0, 26.0);
        tip(bounds, tip_txt);
        drawTextF(label_txt, x, y + 5.0, 13, col_muted);
        _ = self.inputNumApply(field, bounds, target, min, max);
    }

    fn textRowLw(self: *Editor, field: EdField, x: f32, y: f32, w: f32, label_txt: []const u8, target: *[]const u8, lw: f32, tip_txt: []const u8) void {
        const bounds = rect(x + lw, y, w - lw, 26.0);
        tip(bounds, tip_txt);
        drawTextF(label_txt, x, y + 5.0, 13, col_muted);
        _ = self.inputTextApply(field, bounds, target);
    }

    fn colorRow(self: *Editor, field: EdField, x: f32, y: f32, w: f32, label_txt: []const u8, target: *[]const u8, tip_txt: []const u8) void {
        const lw: f32 = 104.0;
        const sw_w: f32 = 46.0;
        const bounds = rect(x + lw + sw_w + 8.0, y, w - lw - sw_w - 8.0, 26.0);
        tip(bounds, tip_txt);
        drawTextF(label_txt, x, y + 5.0, 13, col_muted);
        const sw = rect(x + lw - 2.0, y + 2.0, sw_w, 22.0);
        tip(sw, "Click to open the colour picker");
        color_picker.drawCheckerboard(sw, 6.0);
        rl.drawRectangleRec(sw, render.color(target.*));
        rl.drawRectangleLinesEx(sw, 1.0, col_border);
        if (!gui.isLocked() and !self.cp.open and rl.isMouseButtonPressed(.left) and rl.checkCollisionPointRec(rl.getMousePosition(), sw)) {
            self.cp.openAt(sw, render.parseColor(target.*) orelse .{ .r = 255, .g = 255, .b = 255, .a = 255 });
            self.color_field = field;
            self.active = .none;
            self.session_field = .none;
        }
        _ = self.inputTextApply(field, bounds, target);
    }

    fn colorTarget(self: *Editor, field: EdField) ?*[]const u8 {
        switch (field) {
            .lay_bg => return &self.layout.background,
            .color => {
                const w = self.selectedWidget() orelse return null;
                return &w.color;
            },
            .color2 => {
                const w = self.selectedWidget() orelse return null;
                return &w.color2;
            },
            .fill => {
                const w = self.selectedWidget() orelse return null;
                return &w.fill;
            },
            .track => {
                const w = self.selectedWidget() orelse return null;
                return &w.track;
            },
            .border => {
                const w = self.selectedWidget() orelse return null;
                return &w.border;
            },
            .reverse_color => {
                const w = self.selectedWidget() orelse return null;
                return &w.reverse_color;
            },
            .flash_color => {
                const w = self.selectedWidget() orelse return null;
                return &w.flash_color;
            },
            .label_color => {
                const w = self.selectedWidget() orelse return null;
                return &w.label_color;
            },
            .accent_color => {
                const w = self.selectedWidget() orelse return null;
                return &w.accent_color;
            },
            .on_fill => {
                const w = self.selectedWidget() orelse return null;
                return &w.on_fill;
            },
            .off_fill => {
                const w = self.selectedWidget() orelse return null;
                return &w.off_fill;
            },
            .on_text_color => {
                const w = self.selectedWidget() orelse return null;
                return &w.on_text_color;
            },
            .off_text_color => {
                const w = self.selectedWidget() orelse return null;
                return &w.off_text_color;
            },
            .on_border => {
                const w = self.selectedWidget() orelse return null;
                return &w.on_border;
            },
            .off_border => {
                const w = self.selectedWidget() orelse return null;
                return &w.off_border;
            },
            else => return null,
        }
    }

    fn drawColorPopup(self: *Editor) void {
        const target = self.colorTarget(self.color_field) orelse {
            self.cp.close();
            self.color_field = .none;
            return;
        };
        const initial = render.parseColor(target.*) orelse rl.Color{ .r = 255, .g = 255, .b = 255, .a = 255 };
        if (color_picker.drawPopup(&self.cp, "COLOR PICKER", initial, col_panel, col_border, col_text, col_muted, col_accent)) |c| {
            var hbuf: [16]u8 = undefined;
            const hex = render.formatColor(&hbuf, c);
            const dup = self.mem().dupe(u8, hex) catch null;
            if (dup) |d| {
                target.* = d;
                self.noteEdit(self.color_field);
            }
        }
        if (!self.cp.open) self.color_field = .none;
    }

    fn selectorRow(self: *Editor, kind: PickerKind, x: f32, y: f32, w: f32, label_txt: []const u8, tip_txt: []const u8) void {
        self.selectorCell(kind, x, y, w, label_txt, 100.0, tip_txt);
    }

    fn selectorCell(self: *Editor, kind: PickerKind, x: f32, y: f32, w: f32, label_txt: []const u8, lw: f32, tip_txt: []const u8) void {
        const bounds = rect(x + lw, y, w - lw, 26.0);
        tip(bounds, tip_txt);
        drawTextF(label_txt, x, y + 5.0, 13, col_muted);
        if (toggleGroupCount(kind) > 0) {
            const count = toggleGroupCount(kind);
            const gap: f32 = 4.0;
            const total_gap = gap * @as(f32, @floatFromInt(count - 1));
            const bw = @max(24.0, (bounds.width - total_gap) / @as(f32, @floatFromInt(count)));
            const old_kind = self.picker.kind;
            self.picker.kind = kind;
            const cur = self.pickerCurrent();
            var i: usize = 0;
            while (i < count) : (i += 1) {
                const br = rect(bounds.x + @as(f32, @floatFromInt(i)) * (bw + gap), y, bw, 26.0);
                if (toggleButtonZ(br, toggleGroupLabel(kind, i), i == cur)) {
                    self.pickerSelect(i);
                    self.picker.kind = old_kind;
                    return;
                }
            }
            self.picker.kind = old_kind;
            return;
        }
        var lbuf: [128]u8 = undefined;
        const cur_label = self.pickerLabel(kind, &lbuf);
        var bbuf: [160]u8 = undefined;
        if (buttonZ(bounds, fmtZ(&bbuf, "{s}  v", .{cur_label}))) {
            self.openPicker(kind, bounds);
        }
    }

    fn imageRow(self: *Editor, field: EdField, kind: PickerKind, x: f32, y: f32, w: f32, label_txt: []const u8, target: *[]const u8, tip_txt: []const u8) void {
        _ = kind;
        drawTextF(label_txt, x, y + 5.0, 13, col_muted);
        const lw: f32 = 84.0;
        const pick_w: f32 = 56.0;
        const fw = @max(40.0, w - lw - pick_w - 4.0);
        const text_bounds = rect(x + lw, y, fw, 26.0);
        tip(text_bounds, tip_txt);
        _ = self.inputTextApply(field, text_bounds, target);
        const b = rect(x + w - pick_w, y, pick_w, 26.0);
        tip(b, "Browse for an image file");
        if (buttonZ(b, "Pick")) self.openFileBrowser(field);
    }

    fn segmentsRow(self: *Editor, w: *layout.Widget, x: f32, y: f32, wd: f32, tip_txt: []const u8) void {
        const bounds = rect(x + 92.0, y, wd - 92.0, 26.0);
        tip(bounds, tip_txt);
        drawTextF("Segments", x, y + 5.0, 13, col_muted);
        if (self.inputNumToInt(.segments, bounds, @intCast(w.segments), 0, 64)) |ni| {
            const nu: u16 = @intCast(std.math.clamp(ni, 0, 64));
            if (nu != w.segments) {
                w.segments = nu;
                self.noteEdit(.segments);
            }
        }
    }

    fn drawWidgetTab(self: *Editor, w: *layout.Widget, x: f32, yp: *f32, wd: f32) void {
        const half = (wd - 8.0) * 0.5;
        const kind = w.kind;
        const has_channel = switch (kind) {
            .value, .bar, .lamp, .image, .text => true,
            else => false,
        };
        const has_corner = switch (kind) {
            .value, .bar, .image => true,
            else => false,
        };
        const has_align = switch (kind) {
            .text, .value, .waiting, .gear, .lamp => true,
            else => false,
        };
        const has_orientation = kind == .bar;
        const has_shape = switch (kind) {
            .panel, .value, .bar, .tach, .tyres, .lamp, .gear, .shift_light, .image => true,
            else => false,
        };
        const show_arc = (kind == .bar or kind == .tach) and w.shape == .circle;

        // Geometry.
        self.numCell(.x, x, yp.*, half, "X", &w.x, -10000, 10000, "Left edge in layout coords");
        self.numCell(.y, x + half + 8.0, yp.*, half, "Y", &w.y, -10000, 10000, "Top edge in layout coords");
        yp.* += 31.0;
        self.numCell(.w, x, yp.*, half, "W", &w.w, 4, 10000, "Widget width");
        self.numCell(.h, x + half + 8.0, yp.*, half, "H", &w.h, 4, 10000, "Widget height");
        yp.* += 33.0;
        if (has_shape) {
            self.selectorRow(.shape, x, yp.*, wd, "Shape", "Outline shape: rectangle, rounded rectangle or circle");
            yp.* += 31.0;
            if (w.shape == .rounded) {
                self.numCell(.rotation, x, yp.*, half, "Rotate", &w.rotation, -360, 360, "Rotation in degrees around the widget centre");
                self.numCell(.corner_radius, x + half + 8.0, yp.*, half, "Corner", &w.corner_radius, 0, 500, "Corner radius in pixels");
                yp.* += 31.0;
            } else {
                self.numCell(.rotation, x, yp.*, wd, "Rotate", &w.rotation, -360, 360, "Rotation in degrees around the widget centre");
                yp.* += 31.0;
            }
        } else {
            self.numCell(.rotation, x, yp.*, wd, "Rotate", &w.rotation, -360, 360, "Rotation in degrees around the widget centre");
            yp.* += 31.0;
        }

        // Whole-box alignment relative to the layout.
        self.section(x, yp, wd, "ALIGN TO LAYOUT");
        const aw = (wd - 16.0) / 3.0;
        const align_items = [_]struct { label: []const u8, action: AlignAction, tip: []const u8 }{
            .{ .label = "Left", .action = .left, .tip = "Align left edge to layout left" },
            .{ .label = "Center H", .action = .center_h, .tip = "Center horizontally in layout" },
            .{ .label = "Right", .action = .right, .tip = "Align right edge to layout right" },
            .{ .label = "Top", .action = .top, .tip = "Align top edge to layout top" },
            .{ .label = "Center V", .action = .center_v, .tip = "Center vertically in layout" },
            .{ .label = "Bottom", .action = .bottom, .tip = "Align bottom edge to layout bottom" },
        };
        for (align_items, 0..) |item, ai| {
            const col = ai % 3;
            const row = ai / 3;
            const ar = rect(x + @as(f32, @floatFromInt(col)) * (aw + 8.0), yp.* + @as(f32, @floatFromInt(row)) * 31.0, aw, 27.0);
            tip(ar, item.tip);
            if (buttonZ(ar, item.label)) self.alignSelected(item.action);
        }
        yp.* += 66.0;

        // Data binding.
        if (has_channel or kind == .lamp or kind == .tach or has_corner or has_align or has_orientation or show_arc) {
            self.section(x, yp, wd, "DATA");
            if (has_channel) {
                const label = if (kind == .image) "Trigger" else "Channel";
                const tip_text = if (kind == .image)
                    "Telemetry channel whose value controls the ON/OFF image"
                else
                    "Telemetry channel this widget displays or uses";
                self.selectorRow(.channel, x, yp.*, wd, label, tip_text);
                yp.* += 32.0;
            }
            if (kind == .lamp) {
                self.selectorRow(.channel2, x, yp.*, wd, "Active", "Second channel: lamp flashes when this is true");
                yp.* += 32.0;
            }
            if (has_corner) {
                self.selectorRow(.corner, x, yp.*, wd, "Corner", "Which tyre corner this widget uses (FL/FR/RL/RR)");
                yp.* += 32.0;
            }
            if (kind == .tach and !show_arc) {
                self.selectorRow(.edge, x, yp.*, wd, "Edge", "Which side of the strip shows the accent line");
                yp.* += 32.0;
            }
            if (has_align) {
                self.selectorRow(.@"align", x, yp.*, wd, "Align H", "Horizontal text alignment inside the widget");
                yp.* += 32.0;
                self.selectorRow(.valign, x, yp.*, wd, "Align V", "Vertical text alignment inside the widget");
                yp.* += 32.0;
            }
            if (has_orientation) {
                self.selectorRow(.orientation, x, yp.*, wd, "Orient", "Bar direction: horizontal or vertical");
                yp.* += 32.0;
            }
            if (show_arc) {
                self.section(x, yp, wd, "CIRCULAR");
                self.numCell(.arc_degrees, x, yp.*, wd, "Sweep deg", &w.arc_degrees, 10, 360, "Total arc sweep in degrees (e.g. 270 for a tach)");
                yp.* += 31.0;
                self.numCell(.start_angle, x, yp.*, wd, "Start deg", &w.start_angle, -360, 360, "Start angle in degrees (0 = east, clockwise; 135 starts lower-left)");
                yp.* += 31.0;
                self.numCell(.bar_thickness, x, yp.*, wd, "Thickness", &w.bar_thickness, 0, 500, "Ring thickness in pixels (0 = automatic)");
                yp.* += 31.0;
                if (kind == .tach) {
                    self.checkRow(rect(x, yp.*, wd, 24.0), "Center text", &w.show_center_text, "Show the numeric RPM readout in the centre of the circular tach");
                    yp.* += 30.0;
                    self.segmentsRow(w, x, yp.*, wd, "Number of segments around the circular tach (0 = smooth)");
                    yp.* += 31.0;
                }
            }
            yp.* += 4.0;
        }

        // Custom images.
        if (kind == .image) {
            self.section(x, yp, wd, "IMAGE");
            drawTextF("Use Pick to browse for an image file", x, yp.*, 11, col_muted);
            yp.* += 20.0;
            self.imageRow(.image_off, .image_off, x, yp.*, wd, "Off image", &w.image_off,
                "Path to image shown when trigger is BELOW threshold (relative to data/)");
            yp.* += 31.0;
            self.imageRow(.image_on, .image_on, x, yp.*, wd, "On image", &w.image_on,
                "Path to image shown when trigger is AT/ABOVE threshold (relative to data/)");
            yp.* += 31.0;
            drawTextF("ON image while Trigger >= Threshold; else OFF.", x, yp.*, 11, col_muted);
            yp.* += 22.0;
            self.numCell(.threshold, x, yp.*, wd, "Threshold", &w.threshold, 0, 1, "Trigger value [0..1] where ON image appears");
            yp.* += 35.0;
        }

        // Text content.
        const show_text = kind == .text or kind == .waiting;
        const show_value_text = kind == .value;
        const show_label_text = kind == .bar or kind == .lamp;
        if (show_text or show_value_text or show_label_text) {
            self.section(x, yp, wd, "TEXT");
            if (show_text) {
                self.textRowLw(.text, x, yp.*, wd, "Text", &w.text, 64.0, "Static text to display");
                yp.* += 31.0;
            }
            if (show_value_text) {
                self.textRowLw(.prefix, x, yp.*, wd, "Prefix", &w.prefix, 64.0, "Text before the number (e.g. unit)");
                yp.* += 31.0;
                self.textRowLw(.text, x, yp.*, wd, "Suffix", &w.text, 64.0, "Text after the number (e.g. unit)");
                yp.* += 31.0;
            }
            if (show_label_text) {
                self.textRowLw(.label, x, yp.*, wd, "Label", &w.label, 64.0, "Label shown next to the bar/lamp");
                yp.* += 31.0;
            }
            yp.* += 5.0;
        }

        // Kind-specific options.
        if (kind == .bar) {
            self.section(x, yp, wd, "OPTIONS");
            self.checkRow(rect(x, yp.*, wd, 24.0), "Show label", &w.show_label, "Display the label text alongside the bar");
            yp.* += 28.0;
            self.checkRow(rect(x, yp.*, wd, 24.0), "Gradient", &w.gradient, "Blend Fill to Secondary along a circular bar");
            yp.* += 30.0;
        } else if (kind == .tach) {
            self.section(x, yp, wd, "OPTIONS");
            self.checkRow(rect(x, yp.*, wd, 24.0), "Gradient", &w.gradient, "Blend Fill (low RPM) to Secondary (high RPM)");
            yp.* += 30.0;
        } else if (kind == .lamp) {
            self.section(x, yp, wd, "OPTIONS");
            self.checkRow(rect(x, yp.*, wd, 24.0), "Solid (no flash)", &w.solid, "Stay solid while the Active channel is true");
            yp.* += 30.0;
        } else if (kind == .tyres) {
            self.section(x, yp, wd, "OPTIONS");
            self.checkRow(rect(x, yp.*, half, 24.0), "Show pressure", &w.show_pressure, "Display PSI readout on each tyre");
            self.checkRow(rect(x + half + 8.0, yp.*, half, 24.0), "Show brake", &w.show_brake, "Display brake temperature mini-bar");
            yp.* += 28.0;
            self.checkRow(rect(x, yp.*, half, 24.0), "Show wear", &w.show_wear, "Display tyre wear mini-bar");
            self.checkRow(rect(x + half + 8.0, yp.*, half, 24.0), "Temp colors", &w.temp_colors, "Colour tyres by temperature (off = Fill colour)");
            yp.* += 30.0;
        }

        // Kind-specific numeric fields.
        const show_font = switch (kind) {
            .panel, .tach, .shift_light, .image => false,
            else => true,
        } or (kind == .tach and show_arc);
        const show_offset = kind == .gear;
        const show_dec = kind == .value;
        const show_thr = kind == .shift_light or kind == .gear;
        const show_blink = kind == .lamp or kind == .gear or kind == .shift_light;
        const show_gap = kind == .tyres;
        const show_seg = kind == .tach and !show_arc;
        const show_minmax = kind == .bar;
        const show_unsup = kind == .value;
        const any_numeric = show_font or show_offset or show_dec or show_thr or show_blink or show_gap or show_seg or show_minmax or show_unsup;
        if (any_numeric) {
            self.section(x, yp, wd, "SETTINGS");
            if (show_font) {
                self.numCell(.font_size, x, yp.*, wd, "Font size", &w.font_size, 4, 500, "Main text size in pixels");
                yp.* += 31.0;
            }
            if (show_offset) {
                self.numCell(.text_offset_y, x, yp.*, wd, "Text off Y", &w.text_offset_y, -500, 500, "Vertical nudge for the gear number");
                yp.* += 31.0;
            }
            if (show_dec) {
                const bounds = rect(x + 92.0, yp.*, wd - 92.0, 26.0);
                tip(bounds, "Decimal places for the value");
                drawTextF("Decimals", x, yp.* + 5.0, 13, col_muted);
                if (self.inputNumToInt(.decimals, bounds, @intCast(w.decimals), 0, 3)) |ni| {
                    const nu: u8 = @intCast(std.math.clamp(ni, 0, 3));
                    if (nu != w.decimals) {
                        w.decimals = nu;
                        self.noteEdit(.decimals);
                    }
                }
                yp.* += 31.0;
            }
            if (show_thr) {
                self.numCell(.threshold, x, yp.*, wd, "Threshold", &w.threshold, 0, 1, "RPM ratio [0..1] where flash/shift triggers");
                yp.* += 31.0;
            }
            if (show_blink) {
                const bounds = rect(x + 92.0, yp.*, wd - 92.0, 26.0);
                tip(bounds, "Flash interval in milliseconds (0 = solid, no flash)");
                drawTextF("Blink ms", x, yp.* + 5.0, 13, col_muted);
                if (self.inputNumU32(.blink_ms, bounds, w.blink_ms, 0, 5000)) |nv| {
                    if (nv != w.blink_ms) {
                        w.blink_ms = nv;
                        self.noteEdit(.blink_ms);
                    }
                }
                yp.* += 31.0;
            }
            if (show_gap) {
                self.numCell(.gap, x, yp.*, wd, "Gap", &w.gap, 0, 2000, "Spacing between items in pixels");
                yp.* += 31.0;
            }
            if (show_seg) {
                self.segmentsRow(w, x, yp.*, wd, "Number of segments in the linear RPM strip (0 = smooth)");
                yp.* += 31.0;
            }
            if (show_minmax) {
                self.numCell(.min, x, yp.*, wd, "Min", &w.min, -100000, 100000, "Value mapped to empty bar");
                yp.* += 31.0;
                self.numCell(.max, x, yp.*, wd, "Max (0=auto)", &w.max, 0, 1000000, "Value mapped to full bar (0 = auto from telemetry)");
                yp.* += 31.0;
            }
            if (show_unsup) {
                self.selectorRow(.unsupported, x, yp.*, wd, "Unavailable", "How to display when the bound channel has no data");
                yp.* += 32.0;
            }
            yp.* += 5.0;
        }

        const bw = (wd - 8.0) * 0.5;
        const dup_b = rect(x, yp.*, bw, 30.0);
        tip(dup_b, "Create a copy of this widget (Ctrl+D)");
        if (buttonZ(dup_b, "Duplicate")) {
            self.duplicateSelected();
            yp.* += 31.0;
            return;
        }
        const del_b = rect(x + bw + 8.0, yp.*, bw, 30.0);
        tip(del_b, "Remove this widget (Del)");
        if (buttonZ(del_b, "Delete")) {
            self.deleteSelected();
            yp.* += 31.0;
            return;
        }
        yp.* += 36.0;
        const up_b = rect(x, yp.*, bw, 30.0);
        tip(up_b, "Move widget up in draw order ([)");
        if (buttonZ(up_b, "Bring Up")) {
            self.reorderSelected(1);
            yp.* += 31.0;
            return;
        }
        const down_b = rect(x + bw + 8.0, yp.*, bw, 30.0);
        tip(down_b, "Move widget down in draw order (])");
        if (buttonZ(down_b, "Send Down")) {
            self.reorderSelected(-1);
            yp.* += 31.0;
            return;
        }
        yp.* += 31.0;
        var idbuf: [64]u8 = undefined;
        drawTextF(fmtZ(&idbuf, "Widget #{d} | {s}", .{ w.id, @tagName(w.kind) }), x, yp.*, 12, col_muted);
        yp.* += 20.0;
    }

    fn drawColorsTab(self: *Editor, w: *layout.Widget, x: f32, yp: *f32, wd: f32) void {
        const kind = w.kind;
        const half = (wd - 8.0) * 0.5;

        // Determine which color fields are relevant for this widget kind.
        const use_text = switch (kind) {
            .text, .value, .waiting, .lamp, .gear, .bar, .tyres, .tach => true,
            else => false,
        };
        const use_color2 = switch (kind) {
            .gear, .tach, .bar => true,
            else => false,
        };
        const use_fill = switch (kind) {
            .panel, .value, .bar, .tach, .lamp, .gear, .shift_light, .image, .tyres => true,
            else => false,
        };
        const use_track = switch (kind) {
            .bar, .tach, .tyres => true,
            else => false,
        };
        const use_border = kind != .waiting and kind != .text;
        const use_reverse = kind == .gear;
        const use_flash = kind == .gear or kind == .shift_light;
        const use_label = kind == .bar or kind == .lamp;
        const use_accent = kind == .tach;

        drawTextF("Hex #RRGGBB or #RRGGBBAA", x, yp.*, 12, col_accent);
        yp.* += 22.0;
        if (use_text) {
            self.colorRow(.color, x, yp.*, wd, "Text", &w.color, "Main text / value colour");
            yp.* += 31.0;
        }
        if (use_color2) {
            const c2_label = if (kind == .tach) "High RPM" else if (kind == .bar) "Grad high" else "Secondary";
            const c2_tip = if (kind == .tach)
                "High-RPM end of the tach gradient (Fill = low RPM)"
            else if (kind == .bar)
                "High end colour when Gradient is enabled"
            else
                "Alternate colour (reverse gear / redline flash)";
            self.colorRow(.color2, x, yp.*, wd, c2_label, &w.color2, c2_tip);
            yp.* += 31.0;
        }
        if (use_fill) {
            const fill_tip = if (kind == .tach)
                "Low-RPM colour (gradient start) / strip fill"
            else
                "Background, bar fill or lamp-on colour";
            self.colorRow(.fill, x, yp.*, wd, "Fill", &w.fill, fill_tip);
            yp.* += 31.0;
        }
        if (use_track) {
            self.colorRow(.track, x, yp.*, wd, "Track", &w.track, "Empty background / empty-bar colour");
            yp.* += 31.0;
        }
        if (use_border) {
            self.colorRow(.border, x, yp.*, wd, "Border", &w.border, "Outline colour");
            yp.* += 31.0;
        }
        yp.* += 5.0;

        self.section(x, yp, wd, "OVERRIDES");
        if (use_reverse) {
            self.colorRow(.reverse_color, x, yp.*, wd, "Reverse", &w.reverse_color, "Colour when gear is reverse (defaults to Secondary)");
            yp.* += 31.0;
        }
        if (use_flash) {
            self.colorRow(.flash_color, x, yp.*, wd, "Flash", &w.flash_color, "Colour during redline flash (defaults to Secondary)");
            yp.* += 31.0;
        }
        if (use_label) {
            self.colorRow(.label_color, x, yp.*, wd, "Label", &w.label_color, "Label text colour (defaults to Border)");
            yp.* += 31.0;
        }
        if (use_accent) {
            self.colorRow(.accent_color, x, yp.*, wd, "Accent", &w.accent_color, "Accent colour for the tach edge strip (defaults to Border)");
            yp.* += 31.0;
        }
        yp.* += 5.0;

        if (kind == .lamp) {
            self.section(x, yp, wd, "LAMP STATES");
            self.colorRow(.on_fill, x, yp.*, wd, "On bg", &w.on_fill, "Background colour while the lamp is lit");
            yp.* += 31.0;
            self.colorRow(.off_fill, x, yp.*, wd, "Off bg", &w.off_fill, "Background colour while the lamp is off");
            yp.* += 31.0;
            self.colorRow(.on_text_color, x, yp.*, wd, "On text", &w.on_text_color, "Text colour while the lamp is lit");
            yp.* += 31.0;
            self.colorRow(.off_text_color, x, yp.*, wd, "Off text", &w.off_text_color, "Text colour while the lamp is off");
            yp.* += 31.0;
            self.colorRow(.on_border, x, yp.*, wd, "On brdr", &w.on_border, "Border colour while the lamp is lit");
            yp.* += 31.0;
            self.colorRow(.off_border, x, yp.*, wd, "Off brdr", &w.off_border, "Border colour while the lamp is off");
            yp.* += 31.0;
            yp.* += 5.0;
        }

        self.section(x, yp, wd, "STYLE");
        self.numCell(.border_width, x, yp.*, half, "Brdr", &w.border_width, 0, 50, "Outline thickness (0 = none)");
        self.numCell(.opacity, x + half + 8.0, yp.*, half, "Opac", &w.opacity, 0, 1, "Overall opacity [0..1]");
        yp.* += 31.0;
    }

    fn drawLayoutTab(self: *Editor, x: f32, yp: *f32, wd: f32) void {
        const half = (wd - 8.0) * 0.5;
        drawTextF("LAYOUT", x, yp.*, 14, col_accent);
        yp.* += 24.0;
        self.textRowLw(.lay_id, x, yp.*, wd, "ID", &self.layout.id, 64.0, "Unique layout identifier (no spaces, used for CLI)");
        yp.* += 31.0;
        self.textRowLw(.lay_name, x, yp.*, wd, "Name", &self.layout.name, 64.0, "Display name shown in launcher");
        yp.* += 31.0;
        self.numCell(.lay_w, x, yp.*, half, "Width", &self.layout.width, 16, 7680, "Base layout width in pixels");
        self.numCell(.lay_h, x + half + 8.0, yp.*, half, "Height", &self.layout.height, 16, 4320, "Base layout height in pixels");
        yp.* += 31.0;
        self.colorRow(.lay_bg, x, yp.*, wd, "Background", &self.layout.background, "Canvas background colour");
        yp.* += 31.0;
        self.selectorRow(.scale, x, yp.*, wd, "Scale", "Fit = keep aspect, Cover = fill screen (may crop)");
        yp.* += 38.0;

        const bw = (wd - 8.0) * 0.5;
        const new_b = rect(x, yp.*, bw, 30.0);
        tip(new_b, "Create a blank layout (Ctrl+N)");
        if (buttonZ(new_b, "New Layout")) {
            self.newLayout();
            yp.* += 36.0;
            return;
        }
        const save_b = rect(x + bw + 8.0, yp.*, bw, 30.0);
        tip(save_b, "Write layout to data/layouts/ (Ctrl+S)");
        if (buttonZ(save_b, "Save Layout")) {
            _ = self.saveLayout();
            yp.* += 36.0;
            return;
        }
        yp.* += 38.0;

        self.section(x, yp, wd, "WIDGETS (TOP FIRST)");
        if (self.layout.widgets.len == 0) {
            drawTextF("No widgets yet. Use the palette on the left.", x, yp.*, 13, col_muted);
            yp.* += 22.0;
            return;
        }
        var idx = self.layout.widgets.len;
        while (idx > 0) {
            idx -= 1;
            const w = &self.layout.widgets[idx];
            var lbuf: [160]u8 = undefined;
            const sel = w.id == self.selected_id;
            const txt = fmtZ(&lbuf, "{s}#{d} {s}  [{d},{d} {d}x{d}]", .{
                if (sel) "> " else "  ",
                w.id,
                w.kind.label(),
                @as(i32, @intFromFloat(@round(w.x))),
                @as(i32, @intFromFloat(@round(w.y))),
                @as(i32, @intFromFloat(@round(w.w))),
                @as(i32, @intFromFloat(@round(w.h))),
            });
            const btn_b = rect(x, yp.*, wd, 25.0);
            tip(btn_b, "Click to select this widget for editing");
            if (buttonZ(btn_b, txt)) {
                self.selected_id = w.id;
                self.active = .none;
                self.session_field = .none;
                self.inspector_tab = 0;
                yp.* += 28.0;
                return;
            }
            yp.* += 28.0;
        }
        yp.* += 8.0;
    }
};

// ---------------------------------------------------------------------------
// Layout loading helpers
// ---------------------------------------------------------------------------

fn isPathLike(spec: []const u8) bool {
    if (std.mem.endsWith(u8, spec, ".json")) return true;
    if (std.mem.indexOfScalar(u8, spec, '/') != null) return true;
    if (std.mem.indexOfScalar(u8, spec, '\\') != null) return true;
    return false;
}

fn loadLayoutSpec(store: *const Store, arena: std.mem.Allocator, spec: []const u8) !layout.Layout {
    if (isPathLike(spec)) {
        const p = if (std.fs.path.isAbsolute(spec))
            try arena.dupe(u8, spec)
        else
            try std.fs.path.join(arena, &.{ store.data_dir, spec });
        const bytes = try std.Io.Dir.cwd().readFileAlloc(store.io, p, store.gpa, .limited(paths.max_file_bytes));
        defer store.gpa.free(bytes);
        return layout.load(arena, bytes);
    }
    const rel = try std.fmt.allocPrint(arena, "layouts/{s}{s}", .{ spec, layout.file_suffix });
    if (store.exists(rel)) {
        const bytes = try store.readAlloc(rel, paths.max_file_bytes);
        defer store.gpa.free(bytes);
        return layout.load(arena, bytes);
    }
    if (try builtins.get(arena, spec)) |l| return l;
    return error.FileNotFound;
}

fn scanLayouts(store: *const Store, arena: std.mem.Allocator) [][]const u8 {
    var list: std.ArrayList([]const u8) = .empty;
    const dir_path = store.path("layouts") catch return &.{};
    defer store.gpa.free(dir_path);
    var dir = std.Io.Dir.cwd().openDir(store.io, dir_path, .{ .iterate = true }) catch return &.{};
    defer dir.close(store.io);
    var it = dir.iterate();
    while (it.next(store.io) catch null) |entry| {
        if (!std.mem.endsWith(u8, entry.name, layout.file_suffix)) continue;
        const id = entry.name[0 .. entry.name.len - layout.file_suffix.len];
        const dup = arena.dupe(u8, id) catch continue;
        list.append(arena, dup) catch continue;
    }
    const slice = list.toOwnedSlice(arena) catch return &.{};
    std.mem.sort([]const u8, slice, {}, struct {
        fn less(_: void, a: []const u8, b: []const u8) bool {
            return std.mem.order(u8, a, b) == .lt;
        }
    }.less);
    return slice;
}

fn scanImages(store: *const Store, arena: std.mem.Allocator) [][]const u8 {
    var list: std.ArrayList([]const u8) = .empty;
    const dir_path = store.path("assets/images") catch return &.{};
    defer store.gpa.free(dir_path);
    var dir = std.Io.Dir.cwd().openDir(store.io, dir_path, .{ .iterate = true }) catch return &.{};
    defer dir.close(store.io);
    var it = dir.iterate();
    while (it.next(store.io) catch null) |entry| {
        if (entry.kind == .directory) continue;
        const lower_exts = [_][]const u8{ ".png", ".jpg", ".jpeg", ".bmp", ".tga", ".gif", ".qoi" };
        var ok = false;
        for (lower_exts) |ext| {
            if (entry.name.len > ext.len and std.ascii.eqlIgnoreCase(entry.name[entry.name.len - ext.len ..], ext)) {
                ok = true;
                break;
            }
        }
        if (!ok) continue;
        const rel = std.fmt.allocPrint(arena, "assets/images/{s}", .{entry.name}) catch continue;
        list.append(arena, rel) catch continue;
    }
    const slice = list.toOwnedSlice(arena) catch return &.{};
    std.mem.sort([]const u8, slice, {}, struct {
        fn less(_: void, a: []const u8, b: []const u8) bool {
            return std.mem.order(u8, a, b) == .lt;
        }
    }.less);
    return slice;
}

fn resolveFont(store: *const Store) ![]u8 {
    const gpa = store.gpa;
    if (store.exists("assets/font.ttf")) return store.path("assets/font.ttf");
    if (rl.fileExists("C:/Windows/Fonts/arialbd.ttf")) return gpa.dupe(u8, "C:/Windows/Fonts/arialbd.ttf");
    return gpa.dupe(u8, "");
}

// ---------------------------------------------------------------------------
// Entry point
// ---------------------------------------------------------------------------

pub fn modeEditor(init: std.process.Init, layout_arg: ?[]const u8) !void {
    const io = init.io;
    var store = Store.init(io, init.gpa) catch {
        return;
    };
    defer store.deinit();
    builtins.ensureFiles(init.arena.allocator(), &store) catch {};

    rl.setConfigFlags(.{ .window_resizable = true, .vsync_hint = true });
    rl.initWindow(1440, 860, "simdash editor");
    defer rl.closeWindow();
    rl.setWindowMinSize(1000, 620);
    rl.setExitKey(.null);
    rl.setTargetFPS(60);
    const ar = init.arena.allocator();
    const cfg = config.load(&store, ar) catch config.defaultConfig(ar) catch config.Config{};
    applyTheme(cfg.theme);
    ui_font.initWithFont(&store, cfg.theme.font);
    defer ui_font.deinit();

    var ed = Editor.create(init, &store) catch |err| {
        var buf: [256]u8 = undefined;
        const msg = std.fmt.bufPrint(&buf, "simdash: editor init failed: {s}\n", .{@errorName(err)}) catch "";
        std.Io.File.stderr().writeStreamingAll(io, msg) catch {};
        return;
    };
    defer ed.deinit();
    ed.refreshLayouts();

    const spec = layout_arg orelse builtins.acr_rally_id;
    if (!ed.openLayoutSpec(spec)) {
        _ = ed.openLayoutSpec(builtins.acr_rally_id);
    }

    while (!rl.windowShouldClose()) {
        const now = rl.getTime();
        const tick_ms: u32 = @truncate(@as(u64, @intFromFloat(@min(@max(now, 0.0) * 1000.0, 4_000_000_000.0))));
        ed.draw(tick_ms);
    }
}
