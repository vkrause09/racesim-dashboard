//! Versioned `.sdash.json` dashboard layout schema.
//!
//! A layout is a list of widgets on a fixed base resolution. Widgets bind to
//! canonical telemetry channels, so the same layout runs on any backend.

const std = @import("std");
const telemetry = @import("telemetry.zig");
const units = @import("units.zig");

pub const schema_version = 1;
pub const file_suffix = ".sdash.json";

pub const Align = enum { left, center, right };
pub const VAlign = enum { top, middle, bottom };
pub const Shape = enum { rect, rounded, circle };
pub const Orientation = enum { horizontal, vertical };
pub const Edge = enum { top, bottom, left, right };
pub const Scale = enum { fit, cover };
pub const Unsupported = enum { placeholder, hide, zero };

pub const Kind = enum {
    panel,
    text,
    value,
    bar,
    tach,
    tyres,
    lamp,
    gear,
    shift_light,
    waiting,
    image,

    pub fn label(self: Kind) []const u8 {
        return switch (self) {
            .panel => "Panel",
            .text => "Text",
            .value => "Value",
            .bar => "Bar",
            .tach => "Tach strip",
            .tyres => "Tyres",
            .lamp => "Lamp",
            .gear => "Gear",
            .shift_light => "Shift light",
            .waiting => "Waiting msg",
            .image => "Image",
        };
    }

    pub fn fromName(name: []const u8) ?Kind {
        return std.meta.stringToEnum(Kind, name);
    }
};

pub const Widget = struct {
    kind: Kind = .panel,
    /// Editor identity, not persisted meaningfully.
    id: u32 = 0,

    x: f32 = 0,
    y: f32 = 0,
    w: f32 = 100,
    h: f32 = 40,

    channel: telemetry.Channel = .none,
    /// Secondary channel, used by lamps (active state).
    channel2: telemetry.Channel = .none,
    corner: telemetry.Corner = .fl,

    text: []const u8 = "",
    prefix: []const u8 = "",
    label: []const u8 = "",
    show_label: bool = true,

    /// Custom image widget: paths are relative to `data/` (for example
    /// `assets/images/tc_off.png`). `image_on` is shown while `channel` is
    /// at or above `threshold`; otherwise `image_off` is shown.
    image_off: []const u8 = "",
    image_on: []const u8 = "",

    font_size: f32 = 20,
    label_size: f32 = 20,
    @"align": Align = .left,
    valign: VAlign = .middle,
    /// Outline shape for panels, lamps, shift lights, bars and backgrounds.
    shape: Shape = .rect,
    /// Corner radius in pixels when `shape == .rounded`.
    corner_radius: f32 = 12,
    /// Rotation in degrees around the widget centre.
    rotation: f32 = 0,
    decimals: u8 = 0,
    /// Vertical text offset inside the widget (used by the large gear readout).
    text_offset_y: f32 = 0,

    color: []const u8 = "#ffffff",
    /// Secondary colour (flash text, reverse gear, gradient high colour).
    color2: []const u8 = "#ff3030",
    fill: []const u8 = "#000000",
    track: []const u8 = "#1c1e26",
    border: []const u8 = "#28303e",
    /// Optional overrides for widgets with several label styles.
    reverse_color: []const u8 = "",
    flash_color: []const u8 = "",
    label_color: []const u8 = "",
    accent_color: []const u8 = "",
    /// Explicit on/off colours for lamps (fall back to color/fill/border).
    on_fill: []const u8 = "",
    off_fill: []const u8 = "",
    on_text_color: []const u8 = "",
    off_text_color: []const u8 = "",
    on_border: []const u8 = "",
    off_border: []const u8 = "",
    /// Lamp stays solid instead of flashing while its active channel is true.
    solid: bool = false,
    border_width: f32 = 0,
    opacity: f32 = 1,

    orientation: Orientation = .horizontal,
    /// Which side of a tach strip carries the accent line.
    edge: Edge = .bottom,
    /// Reverse pedal order (vertical pedal stacks read E C B T left to right).
    reverse_order: bool = false,
    min: f32 = 0,
    /// 0 = derive the maximum from telemetry (max rpm, fuel capacity, ...).
    max: f32 = 0,
    threshold: f32 = 0.9,
    gap: f32 = 0,
    segments: u16 = 0,
    /// Circular bar/tach geometry: sweep in degrees, start angle (0 = east,
    /// clockwise) and ring thickness in pixels (0 = auto).
    arc_degrees: f32 = 270,
    start_angle: f32 = 135,
    bar_thickness: f32 = 0,
    /// Gradient between `fill` (low) and `color2` (high) for tachs / bars.
    gradient: bool = false,
    /// Circular tach: show the numeric RPM readout in the centre.
    show_center_text: bool = true,

    show_pressure: bool = true,
    show_brake: bool = true,
    show_wear: bool = false,
    show_handbrake: bool = true,
    /// Tyres: colour boxes by temperature (off = use Fill colour).
    temp_colors: bool = true,
    blink_ms: u32 = 80,

    throttle_color: []const u8 = "",
    brake_color: []const u8 = "",
    clutch_color: []const u8 = "",
    handbrake_color: []const u8 = "",

    unit_override: ?units.System = null,
    unsupported: Unsupported = .placeholder,

    pub fn rect(self: Widget) struct { x: f32, y: f32, w: f32, h: f32 } {
        return .{ .x = self.x, .y = self.y, .w = self.w, .h = self.h };
    }

    pub fn contains(self: Widget, px: f32, py: f32) bool {
        return px >= self.x and py >= self.y and px <= self.x + self.w and py <= self.y + self.h;
    }

    pub fn defaults(kind: Kind) Widget {
        var w: Widget = .{ .kind = kind };
        switch (kind) {
            .panel => w = .{ .kind = kind, .x = 0, .y = 80, .w = 250, .h = 440, .fill = "#12141a", .border = "#28303e", .border_width = 1 },
            .text => w = .{ .kind = kind, .w = 200, .h = 24, .text = "TEXT", .font_size = 20, .color = "#9aa0a6" },
            .value => w = .{ .kind = kind, .w = 200, .h = 60, .channel = .speed, .font_size = 72, .color = "#ffffff", .fill = "#00000000" },
            .bar => w = .{ .kind = kind, .w = 300, .h = 16, .channel = .throttle, .fill = "#13ba0d", .track = "#202020", .border_width = 1 },
            .tach => w = .{ .kind = kind, .x = 0, .y = 0, .w = 1024, .h = 80, .track = "#16181e", .fill = "#00ff00", .color = "#ff0000", .color2 = "#ff3030", .border = "#00b4ff", .gradient = true, .segments = 4, .arc_degrees = 270, .start_angle = 135 },
            .tyres => w = .{ .kind = kind, .w = 228, .h = 188, .gap = 12, .border_width = 2, .border = "#000000", .fill = "#282828", .color = "#ffffff", .temp_colors = true },
            .lamp => w = .{
                .kind = kind,
                .w = 108,
                .h = 72,
                .label = "TC",
                .color = "#ff8c00",
                .channel = .tc_enabled,
                .channel2 = .tc_active,
                .fill = "#000000",
                .border = "#303030",
                .border_width = 2,
                .on_fill = "#ff8c00",
                .off_fill = "#000000",
                .on_text_color = "#000000",
                .off_text_color = "#777777",
                .on_border = "#ff8c00",
                .off_border = "#303030",
            },
            .gear => w = .{ .kind = kind, .w = 200, .h = 300, .font_size = 350, .color = "#f5f5f5", .@"align" = .center, .valign = .middle, .fill = "#00000000" },
            .shift_light => w = .{ .kind = kind, .w = 323, .h = 330, .fill = "#d20000", .threshold = 0.9, .border_width = 0 },
            .waiting => w = .{ .kind = kind, .w = 400, .h = 55, .text = "WAITING FOR TELEMETRY", .font_size = 55, .color = "#969696" },
            .image => w = .{ .kind = kind, .w = 96, .h = 96, .channel = .tc_active, .threshold = 0.5, .track = "#00000000", .border_width = 0 },
        }
        return w;
    }
};

pub const Layout = struct {
    schema: u32 = schema_version,
    id: []const u8 = "untitled",
    name: []const u8 = "Untitled",
    width: f32 = 1024,
    height: f32 = 600,
    background: []const u8 = "#000000",
    scale: Scale = .fit,
    widgets: []Widget = &.{},

    pub fn findWidget(self: *Layout, id: u32) ?*Widget {
        for (self.widgets) |*w| {
            if (w.id == id) return w;
        }
        return null;
    }

    pub fn nextId(self: *const Layout) u32 {
        var max: u32 = 0;
        for (self.widgets) |w| max = @max(max, w.id);
        return max + 1;
    }

    pub fn add(self: *Layout, allocator: std.mem.Allocator, w: Widget) !*Widget {
        var list = std.ArrayList(Widget).fromOwnedSlice(self.widgets);
        errdefer self.widgets = list.items;
        try list.append(allocator, w);
        self.widgets = list.items;
        return &self.widgets[self.widgets.len - 1];
    }

    pub fn remove(self: *Layout, id: u32) void {
        var i: usize = 0;
        while (i < self.widgets.len) : (i += 1) {
            if (self.widgets[i].id == id) {
                var j = i;
                while (j + 1 < self.widgets.len) : (j += 1) self.widgets[j] = self.widgets[j + 1];
                self.widgets = self.widgets[0 .. self.widgets.len - 1];
                return;
            }
        }
    }

    /// Moves a widget one step up (+1) or down (-1) in draw order.
    pub fn moveZ(self: *Layout, id: u32, delta: i32) void {
        const idx = blk: {
            for (self.widgets, 0..) |w, i| {
                if (w.id == id) break :blk i;
            }
            return;
        };
        const target = @as(i64, @intCast(idx)) + delta;
        if (target < 0 or target >= self.widgets.len) return;
        const t: usize = @intCast(target);
        const tmp = self.widgets[idx];
        self.widgets[idx] = self.widgets[t];
        self.widgets[t] = tmp;
    }
};

pub const LoadError = error{
    UnsupportedSchema,
    InvalidLayout,
    InvalidSize,
    DuplicateWidgetId,
    TooManyWidgets,
};

pub fn load(arena: std.mem.Allocator, bytes: []const u8) !Layout {
    var root = try std.json.parseFromSliceLeaky(std.json.Value, arena, bytes, .{
        .allocate = .alloc_always,
    });
    if (root != .object) return error.InvalidLayout;
    const raw_widgets: []std.json.Value = if (root.object.get("widgets")) |wv| switch (wv) {
        .array => |a| a.items,
        .null => &.{},
        else => return error.InvalidLayout,
    } else &.{};
    _ = root.object.swapRemove("widgets");
    var layout = try std.json.parseFromValueLeaky(Layout, arena, root, .{
        .ignore_unknown_fields = true,
        .allocate = .alloc_always,
    });

    var widgets: std.ArrayList(Widget) = .empty;
    for (raw_widgets) |*wv| {
        if (wv.* != .object) continue;
        const kind_val = wv.object.get("kind") orelse continue;
        const kind_name = switch (kind_val) {
            .string => |s| s,
            else => continue,
        };
        if (Kind.fromName(kind_name)) |_| {
            const w = try std.json.parseFromValueLeaky(Widget, arena, wv.*, .{
                .ignore_unknown_fields = true,
                .allocate = .alloc_always,
            });
            try widgets.append(arena, w);
        } else if (std.mem.eql(u8, kind_name, "delta") or std.mem.eql(u8, kind_name, "progress")) {
            // Removed composite kinds are loaded as their value-widget equivalent.
            try wv.object.put(arena, "kind", .{ .string = "value" });
            try wv.object.put(arena, "channel", .{ .string = kind_name });
            const w = try std.json.parseFromValueLeaky(Widget, arena, wv.*, .{
                .ignore_unknown_fields = true,
                .allocate = .alloc_always,
            });
            try widgets.append(arena, w);
        }
        // Other removed composite widgets (lap panel, pedals, power bars) are
        // skipped so older saved layouts still open in the editor.
    }
    layout.widgets = widgets.items;
    try validate(layout);
    return layout;
}

pub fn validate(layout: Layout) LoadError!void {
    if (layout.schema > schema_version) return error.UnsupportedSchema;
    if (layout.width < 16 or layout.height < 16) return error.InvalidSize;
    if (layout.widgets.len > 2048) return error.TooManyWidgets;
    for (layout.widgets, 0..) |a, i| {
        for (layout.widgets[0..i]) |b| {
            if (a.id == b.id and a.id != 0) return error.DuplicateWidgetId;
        }
    }
}

pub fn save(allocator: std.mem.Allocator, layout: *const Layout) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(allocator);
    defer out.deinit();
    try std.json.Stringify.value(layout, .{ .whitespace = .indent_2 }, &out.writer);
    return out.toOwnedSlice();
}

pub fn errorMessage(err: anyerror) []const u8 {
    return switch (err) {
        error.UnsupportedSchema => "Layout was made by a newer version.",
        error.InvalidLayout => "Layout file is not valid JSON.",
        error.InvalidSize => "Layout base size is too small.",
        error.DuplicateWidgetId => "Two widgets share the same id.",
        error.TooManyWidgets => "Layout has too many widgets.",
        error.FileNotFound => "Layout file not found.",
        error.OutOfMemory => "Out of memory.",
        else => "Could not read layout.",
    };
}

test "layout json round trip" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var layout: Layout = .{ .id = "test", .name = "Test" };
    var gear = Widget.defaults(.gear);
    gear.id = 1;
    gear.x = 400;
    _ = try layout.add(a, gear);
    var lamp = Widget.defaults(.lamp);
    lamp.id = 2;
    lamp.channel = .tc_enabled;
    _ = try layout.add(a, lamp);
    var img = Widget.defaults(.image);
    img.id = 3;
    img.image_off = "assets/images/tc_off.png";
    img.image_on = "assets/images/tc_on.png";
    _ = try layout.add(a, img);

    const bytes = try save(a, &layout);
    const parsed = try load(a, bytes);
    try std.testing.expectEqual(@as(usize, 3), parsed.widgets.len);
    try std.testing.expect(parsed.widgets[0].kind == .gear);
    try std.testing.expect(parsed.widgets[1].channel == .tc_enabled);
    try std.testing.expectEqualStrings("assets/images/tc_off.png", parsed.widgets[2].image_off);
    try std.testing.expectEqualStrings("assets/images/tc_on.png", parsed.widgets[2].image_on);
    try std.testing.expectApproxEqAbs(@as(f32, 400), parsed.widgets[0].x, 0.001);
}

test "legacy removed widgets still load" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const json =
        \\{"schema":1,"width":1024,"height":600,"widgets":[
        \\{"kind":"lap_panel","id":1,"x":0,"y":0,"w":200,"h":80},
        \\{"kind":"delta","id":2,"x":10,"y":10,"w":120,"h":40,"font_size":24},
        \\{"kind":"gear","id":3,"x":20,"y":20,"w":100,"h":100}
        \\]}
    ;
    const parsed = try load(a, json);
    try std.testing.expectEqual(@as(usize, 2), parsed.widgets.len);
    try std.testing.expect(parsed.widgets[0].kind == .value);
    try std.testing.expect(parsed.widgets[0].channel == .delta);
    try std.testing.expect(parsed.widgets[1].kind == .gear);
}

test "widget defaults are valid" {
    inline for (@typeInfo(Kind).@"enum".field_values) |val| {
        const kind: Kind = @enumFromInt(val);
        const w = Widget.defaults(kind);
        try std.testing.expect(w.kind == kind);
    }
}
