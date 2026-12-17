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
    decimals: u8 = 0,
    /// Vertical text offset inside the widget (used by the large gear readout).
    text_offset_y: f32 = 0,

    color: []const u8 = "#ffffff",
    /// Secondary colour (delta positive, flash text, reverse gear).
    color2: []const u8 = "#ff3030",
    fill: []const u8 = "#000000",
    track: []const u8 = "#1c1e26",
    border: []const u8 = "#28303e",
    /// Optional overrides for widgets with several label styles.
    reverse_color: []const u8 = "",
    flash_color: []const u8 = "",
    label_color: []const u8 = "",
    accent_color: []const u8 = "",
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

    show_pressure: bool = true,
    show_brake: bool = true,
    show_wear: bool = false,
    show_handbrake: bool = true,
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
            .panel => w = .{ .kind = kind, .x = 0, .y = 80, .w = 250, .h = 440, .fill = "#12141a", .border = "#28303e" },
            .text => w = .{ .kind = kind, .w = 200, .h = 24, .text = "TEXT", .font_size = 20, .color = "#9aa0a6" },
            .value => w = .{ .kind = kind, .w = 200, .h = 60, .channel = .speed, .font_size = 72, .color = "#ffffff" },
            .bar => w = .{ .kind = kind, .w = 300, .h = 16, .channel = .throttle, .fill = "#13ba0d", .track = "#202020" },
            .tach => w = .{ .kind = kind, .x = 0, .y = 0, .w = 1024, .h = 80, .track = "#16181e", .border = "#00b4ff" },
            .tyres => w = .{ .kind = kind, .w = 228, .h = 188, .gap = 12 },
            .lamp => w = .{ .kind = kind, .w = 108, .h = 72, .label = "TC", .color = "#ff8c00", .channel = .tc_enabled, .channel2 = .tc_active },
            .gear => w = .{ .kind = kind, .w = 200, .h = 300, .font_size = 350, .color = "#f5f5f5" },
            .shift_light => w = .{ .kind = kind, .w = 323, .h = 330, .fill = "#d20000", .threshold = 0.9 },
            .waiting => w = .{ .kind = kind, .w = 400, .h = 55, .text = "WAITING FOR TELEMETRY", .font_size = 55, .color = "#969696" },
            .image => w = .{ .kind = kind, .w = 96, .h = 96, .channel = .tc_active, .threshold = 0.5, .track = "#00000000" },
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
    InvalidSize,
    DuplicateWidgetId,
    TooManyWidgets,
};

pub fn load(arena: std.mem.Allocator, bytes: []const u8) !Layout {
    const layout = try std.json.parseFromSliceLeaky(Layout, arena, bytes, .{
        .ignore_unknown_fields = true,
        .allocate = .alloc_always,
    });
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

test "widget defaults are valid" {
    inline for (@typeInfo(Kind).@"enum".field_values) |val| {
        const kind: Kind = @enumFromInt(val);
        const w = Widget.defaults(kind);
        try std.testing.expect(w.kind == kind);
    }
}
