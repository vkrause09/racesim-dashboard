//! Built-in dashboard layouts, recreated from the original ACR and FH6
//! dashboards. They are written to `data/layouts/` on first run so users can
//! open and edit them, and embedded here as a fallback if a file is missing.

const std = @import("std");
const layout = @import("layout.zig");
const tel = @import("telemetry.zig");

pub const acr_rally_id = "acr-rally";
pub const fh6_track_id = "fh6-track";

fn w(base: layout.Widget, overrides: anytype) layout.Widget {
    var out = base;
    inline for (comptime @typeInfo(@TypeOf(overrides)).@"struct".field_names) |field_name| {
        @field(out, field_name) = @field(overrides, field_name);
    }
    return out;
}

pub fn acrLayout(allocator: std.mem.Allocator) !layout.Layout {
    var widgets = std.ArrayList(layout.Widget).empty;
    errdefer widgets.deinit(allocator);

    // Zone panels (black on black; only the edge lines show).
    try widgets.append(allocator, w(layout.Widget.defaults(.panel), .{ .x = 0, .y = 80, .w = 250, .h = 440, .fill = "#000000" }));
    try widgets.append(allocator, w(layout.Widget.defaults(.panel), .{ .x = 250, .y = 80, .w = 2, .h = 440, .fill = "#303030" }));
    try widgets.append(allocator, w(layout.Widget.defaults(.panel), .{ .x = 774, .y = 80, .w = 2, .h = 440, .fill = "#303030" }));
    try widgets.append(allocator, w(layout.Widget.defaults(.panel), .{ .x = 776, .y = 80, .w = 248, .h = 440, .fill = "#000000" }));

    // RPM gradient strips, top and bottom.
    try widgets.append(allocator, w(layout.Widget.defaults(.tach), .{
        .x = 0, .y = 0, .w = 1024, .h = 80,
        .edge = .bottom, .gap = 0, .segments = 0,
        .track = "#000000", .fill = "#00ff00", .color = "#ff0000",
        .accent_color = "#a5a5a58c", .border = "#a5a5a58c",
    }));
    try widgets.append(allocator, w(layout.Widget.defaults(.tach), .{
        .x = 0, .y = 520, .w = 1024, .h = 80,
        .edge = .top, .gap = 0, .segments = 0,
        .track = "#000000", .fill = "#00ff00", .color = "#ff0000",
        .accent_color = "#a5a5a58c", .border = "#a5a5a58c",
    }));

    // Left column: tyres, TC/ABS lamps, stage time.
    try widgets.append(allocator, w(layout.Widget.defaults(.tyres), .{
        .x = 14, .y = 96, .w = 228, .h = 188, .gap = 12, .font_size = 20,
        .show_pressure = true, .show_brake = true, .show_wear = true,
    }));
    try widgets.append(allocator, w(layout.Widget.defaults(.lamp), .{
        .x = 14, .y = 306, .w = 108, .h = 72, .label = "TC",
        .channel = .tc_enabled, .channel2 = .tc_active,
        .font_size = 45, .blink_ms = 140,
        .color = "#ff8c00", .border = "#303030", .border_width = 2,
        .on_fill = "#ff8c00", .off_fill = "#000000",
        .on_text_color = "#000000", .off_text_color = "#777777",
        .on_border = "#ff8c00", .off_border = "#303030",
    }));
    try widgets.append(allocator, w(layout.Widget.defaults(.lamp), .{
        .x = 128, .y = 306, .w = 108, .h = 72, .label = "ABS",
        .channel = .abs_enabled, .channel2 = .abs_active,
        .font_size = 45, .blink_ms = 140,
        .color = "#e62020", .border = "#303030", .border_width = 2,
        .on_fill = "#e62020", .off_fill = "#000000",
        .on_text_color = "#000000", .off_text_color = "#777777",
        .on_border = "#e62020", .off_border = "#303030",
    }));
    try widgets.append(allocator, w(layout.Widget.defaults(.text), .{
        .x = 14, .y = 396, .w = 200, .h = 24, .text = "STAGE TIME",
        .font_size = 20, .color = "#989898",
    }));
    try widgets.append(allocator, w(layout.Widget.defaults(.value), .{
        .x = 14, .y = 418, .w = 228, .h = 55, .channel = .lap_current,
        .font_size = 55, .color = "#ffffff", .@"align" = .left,
    }));

    // Centre: huge gear with shift flash.
    try widgets.append(allocator, w(layout.Widget.defaults(.gear), .{
        .x = 252, .y = 80, .w = 520, .h = 372,
        .font_size = 350, .text_offset_y = 55,
        .threshold = 0.9, .blink_ms = 80,
        .color = "#f5f5f5", .reverse_color = "#ff2828", .flash_color = "#000000",
        .fill = "#ff0000",
    }));

    // Centre-bottom: pedal/clutch input bars (built from generic Bar widgets).
    try widgets.append(allocator, w(layout.Widget.defaults(.bar), .{
        .x = 303, .y = 452, .w = 412, .h = 16,
        .channel = .throttle, .label = "T", .show_label = true,
        .orientation = .horizontal, .font_size = 20,
        .fill = "#13ba0d", .track = "#202020", .border = "#303030", .border_width = 1,
        .label_color = "#989898",
    }));
    try widgets.append(allocator, w(layout.Widget.defaults(.bar), .{
        .x = 303, .y = 473, .w = 412, .h = 16,
        .channel = .brake, .label = "B", .show_label = true,
        .orientation = .horizontal, .font_size = 20,
        .fill = "#ff0303", .track = "#202020", .border = "#303030", .border_width = 1,
        .label_color = "#989898",
    }));
    try widgets.append(allocator, w(layout.Widget.defaults(.bar), .{
        .x = 303, .y = 494, .w = 412, .h = 16,
        .channel = .clutch, .label = "C", .show_label = true,
        .orientation = .horizontal, .font_size = 20,
        .fill = "#919191", .track = "#202020", .border = "#303030", .border_width = 1,
        .label_color = "#989898",
    }));

    // Right column: speed, RPM, stage progress.
    try widgets.append(allocator, w(layout.Widget.defaults(.text), .{
        .x = 788, .y = 96, .w = 100, .h = 24, .channel = .speed,
        .font_size = 20, .color = "#989898",
    }));
    try widgets.append(allocator, w(layout.Widget.defaults(.value), .{
        .x = 788, .y = 118, .w = 220, .h = 120, .channel = .speed,
        .font_size = 120, .color = "#ffffff", .@"align" = .left,
    }));
    try widgets.append(allocator, w(layout.Widget.defaults(.panel), .{ .x = 774, .y = 245, .w = 250, .h = 1, .fill = "#303030" }));
    try widgets.append(allocator, w(layout.Widget.defaults(.text), .{
        .x = 788, .y = 258, .w = 100, .h = 24, .text = "RPM",
        .font_size = 20, .color = "#989898",
    }));
    try widgets.append(allocator, w(layout.Widget.defaults(.value), .{
        .x = 788, .y = 280, .w = 220, .h = 72, .channel = .rpm,
        .font_size = 72, .color = "#ffffff", .@"align" = .left,
    }));
    try widgets.append(allocator, w(layout.Widget.defaults(.panel), .{ .x = 774, .y = 375, .w = 250, .h = 1, .fill = "#303030" }));
    try widgets.append(allocator, w(layout.Widget.defaults(.text), .{
        .x = 788, .y = 388, .w = 100, .h = 24, .text = "STAGE",
        .font_size = 20, .color = "#989898",
    }));
    try widgets.append(allocator, w(layout.Widget.defaults(.value), .{
        .x = 788, .y = 410, .w = 220, .h = 72, .channel = .progress,
        .text = "%", .font_size = 72, .color = "#ffffff", .@"align" = .left,
        .valign = .middle, .fill = "#00000000",
    }));

    try widgets.append(allocator, w(layout.Widget.defaults(.waiting), .{
        .x = 190, .y = 530, .w = 700, .h = 55,
        .text = "WAITING FOR TELEMETRY", .font_size = 55, .color = "#989898",
    }));
    try widgets.append(allocator, w(layout.Widget.defaults(.text), .{
        .x = 14, .y = 488, .w = 220, .h = 24, .text = "v1.0.0 VK Racing",
        .font_size = 20, .color = "#989898",
    }));

    for (widgets.items, 0..) |*item, i| item.id = @intCast(i + 1);

    return .{
        .schema = layout.schema_version,
        .id = acr_rally_id,
        .name = "ACR Rally",
        .width = 1024,
        .height = 600,
        .background = "#000000",
        .scale = .fit,
        .widgets = try widgets.toOwnedSlice(allocator),
    };
}

pub fn fh6Layout(allocator: std.mem.Allocator) !layout.Layout {
    var widgets = std.ArrayList(layout.Widget).empty;
    errdefer widgets.deinit(allocator);

    const panel_col = "#12141a";
    const edge_col = "#28303e";

    // Panels and dividers.
    try widgets.append(allocator, w(layout.Widget.defaults(.panel), .{ .x = 0, .y = 80, .w = 250, .h = 440, .fill = panel_col }));
    try widgets.append(allocator, w(layout.Widget.defaults(.panel), .{ .x = 250, .y = 80, .w = 2, .h = 440, .fill = edge_col }));
    try widgets.append(allocator, w(layout.Widget.defaults(.panel), .{ .x = 125, .y = 80, .w = 2, .h = 280, .fill = edge_col }));
    try widgets.append(allocator, w(layout.Widget.defaults(.panel), .{ .x = 0, .y = 220, .w = 250, .h = 2, .fill = edge_col }));
    try widgets.append(allocator, w(layout.Widget.defaults(.panel), .{ .x = 0, .y = 360, .w = 250, .h = 2, .fill = edge_col }));

    try widgets.append(allocator, w(layout.Widget.defaults(.panel), .{ .x = 774, .y = 80, .w = 250, .h = 440, .fill = panel_col }));
    try widgets.append(allocator, w(layout.Widget.defaults(.panel), .{ .x = 774, .y = 80, .w = 2, .h = 440, .fill = edge_col }));

    try widgets.append(allocator, w(layout.Widget.defaults(.panel), .{ .x = 252, .y = 80, .w = 98, .h = 440, .fill = panel_col }));
    try widgets.append(allocator, w(layout.Widget.defaults(.panel), .{ .x = 350, .y = 80, .w = 1, .h = 440, .fill = edge_col }));
    try widgets.append(allocator, w(layout.Widget.defaults(.panel), .{ .x = 285, .y = 80, .w = 1, .h = 440, .fill = edge_col }));
    try widgets.append(allocator, w(layout.Widget.defaults(.panel), .{ .x = 318, .y = 80, .w = 1, .h = 440, .fill = edge_col }));

    try widgets.append(allocator, w(layout.Widget.defaults(.panel), .{ .x = 676, .y = 80, .w = 98, .h = 440, .fill = panel_col }));
    try widgets.append(allocator, w(layout.Widget.defaults(.panel), .{ .x = 674, .y = 80, .w = 1, .h = 440, .fill = edge_col }));
    try widgets.append(allocator, w(layout.Widget.defaults(.panel), .{ .x = 699, .y = 80, .w = 1, .h = 440, .fill = edge_col }));
    try widgets.append(allocator, w(layout.Widget.defaults(.panel), .{ .x = 724, .y = 80, .w = 1, .h = 440, .fill = edge_col }));
    try widgets.append(allocator, w(layout.Widget.defaults(.panel), .{ .x = 749, .y = 80, .w = 1, .h = 440, .fill = edge_col }));

    try widgets.append(allocator, w(layout.Widget.defaults(.panel), .{ .x = 350, .y = 188, .w = 324, .h = 2, .fill = edge_col }));
    try widgets.append(allocator, w(layout.Widget.defaults(.panel), .{ .x = 774, .y = 430, .w = 250, .h = 1, .fill = edge_col }));
    try widgets.append(allocator, w(layout.Widget.defaults(.panel), .{ .x = 774, .y = 340, .w = 250, .h = 1, .fill = edge_col }));

    // RPM strips.
    try widgets.append(allocator, w(layout.Widget.defaults(.tach), .{
        .x = 0, .y = 0, .w = 1024, .h = 80,
        .edge = .bottom, .gap = 4, .segments = 0,
        .track = "#16181e", .fill = "#00ff00", .color = "#ff3030",
        .border = "#00b4ff78", .border_width = 1,
    }));
    try widgets.append(allocator, w(layout.Widget.defaults(.tach), .{
        .x = 0, .y = 520, .w = 1024, .h = 80,
        .edge = .top, .gap = 1, .segments = 0,
        .track = "#16181e", .fill = "#00ff00", .color = "#ff3030",
        .border = "#00b4ff78", .border_width = 1,
    }));

    // Left panel: power/torque/boost readouts + position.
    try widgets.append(allocator, w(layout.Widget.defaults(.value), .{
        .x = 10, .y = 130, .w = 105, .h = 45, .channel = .power,
        .font_size = 45, .color = "#ffffff", .@"align" = .left,
    }));
    try widgets.append(allocator, w(layout.Widget.defaults(.text), .{
        .x = 10, .y = 195, .w = 105, .h = 24, .channel = .power,
        .font_size = 20, .color = "#b4dce1", .@"align" = .right,
    }));
    try widgets.append(allocator, w(layout.Widget.defaults(.value), .{
        .x = 135, .y = 130, .w = 105, .h = 45, .channel = .torque,
        .font_size = 45, .color = "#ffffff", .@"align" = .left,
    }));
    try widgets.append(allocator, w(layout.Widget.defaults(.text), .{
        .x = 135, .y = 195, .w = 105, .h = 24, .channel = .torque,
        .font_size = 20, .color = "#b4dce1", .@"align" = .right,
    }));
    try widgets.append(allocator, w(layout.Widget.defaults(.value), .{
        .x = 10, .y = 280, .w = 105, .h = 45, .channel = .boost,
        .font_size = 45, .color = "#ffffff", .@"align" = .left, .decimals = 1,
    }));
    try widgets.append(allocator, w(layout.Widget.defaults(.text), .{
        .x = 10, .y = 335, .w = 105, .h = 24, .channel = .boost,
        .font_size = 20, .color = "#b4dce1", .@"align" = .right,
    }));
    try widgets.append(allocator, w(layout.Widget.defaults(.value), .{
        .x = 155, .y = 270, .w = 90, .h = 55, .channel = .position,
        .prefix = "P", .font_size = 55, .color = "#ffffff", .@"align" = .left,
    }));

    // Tyres.
    try widgets.append(allocator, w(layout.Widget.defaults(.tyres), .{
        .x = 25, .y = 372, .w = 195, .h = 135, .gap = 15, .font_size = 20,
        .show_pressure = false, .show_brake = false, .show_wear = false,
    }));

    // Power bars (over the left quarter box), built from generic Bar widgets.
    try widgets.append(allocator, w(layout.Widget.defaults(.bar), .{
        .x = 251, .y = 80, .w = 33, .h = 440,
        .channel = .boost, .orientation = .vertical, .label = "B", .show_label = true,
        .font_size = 20, .fill = "#a103fc", .track = "#1c1e26",
        .border = "#28303e", .border_width = 1, .label_color = "#969ba5",
    }));
    try widgets.append(allocator, w(layout.Widget.defaults(.bar), .{
        .x = 284, .y = 80, .w = 33, .h = 440,
        .channel = .torque, .orientation = .vertical, .label = "T", .show_label = true,
        .font_size = 20, .fill = "#0818ff", .track = "#1c1e26",
        .border = "#28303e", .border_width = 1, .label_color = "#969ba5",
    }));
    try widgets.append(allocator, w(layout.Widget.defaults(.bar), .{
        .x = 317, .y = 80, .w = 33, .h = 440,
        .channel = .power, .orientation = .vertical, .label = "P", .show_label = true,
        .font_size = 20, .fill = "#ff0303", .track = "#1c1e26",
        .border = "#28303e", .border_width = 1, .label_color = "#969ba5",
    }));

    // Centre: delta, shift light, gear.
    try widgets.append(allocator, w(layout.Widget.defaults(.value), .{
        .x = 0, .y = 130, .w = 1024, .h = 55, .channel = .delta,
        .font_size = 55, .@"align" = .center, .valign = .middle,
        .color = "#64d2ff", .fill = "#00000000",
    }));
    try widgets.append(allocator, w(layout.Widget.defaults(.shift_light), .{
        .x = 351, .y = 190, .w = 323, .h = 330,
        .threshold = 0.9, .blink_ms = 80,
        .fill = "#d20000d2", .border = "#ff0000", .border_width = 5,
    }));
    try widgets.append(allocator, w(layout.Widget.defaults(.gear), .{
        .x = 351, .y = 169, .w = 323, .h = 350,
        .font_size = 350, .threshold = 0.95, .blink_ms = 75,
        .color = "#f5f5fa", .reverse_color = "#ff2828", .flash_color = "#ff2828",
        .fill = "#00000000",
    }));

    // Right quarter: pedal stack E C B T (built from generic Bar widgets).
    try widgets.append(allocator, w(layout.Widget.defaults(.bar), .{
        .x = 675, .y = 80, .w = 25, .h = 440,
        .channel = .handbrake, .orientation = .vertical, .label = "E", .show_label = true,
        .font_size = 20, .fill = "#a103fc", .track = "#1c1e26",
        .border = "#28303e", .border_width = 1, .label_color = "#969ba5",
    }));
    try widgets.append(allocator, w(layout.Widget.defaults(.bar), .{
        .x = 700, .y = 80, .w = 25, .h = 440,
        .channel = .clutch, .orientation = .vertical, .label = "C", .show_label = true,
        .font_size = 20, .fill = "#0818ff", .track = "#1c1e26",
        .border = "#28303e", .border_width = 1, .label_color = "#969ba5",
    }));
    try widgets.append(allocator, w(layout.Widget.defaults(.bar), .{
        .x = 725, .y = 80, .w = 25, .h = 440,
        .channel = .brake, .orientation = .vertical, .label = "B", .show_label = true,
        .font_size = 20, .fill = "#ff0303", .track = "#1c1e26",
        .border = "#28303e", .border_width = 1, .label_color = "#969ba5",
    }));
    try widgets.append(allocator, w(layout.Widget.defaults(.bar), .{
        .x = 750, .y = 80, .w = 25, .h = 440,
        .channel = .throttle, .orientation = .vertical, .label = "T", .show_label = true,
        .font_size = 20, .fill = "#13ba0d", .track = "#1c1e26",
        .border = "#28303e", .border_width = 1, .label_color = "#969ba5",
    }));

    // Right panel: speed, RPM, lap panel.
    try widgets.append(allocator, w(layout.Widget.defaults(.text), .{
        .x = 785, .y = 345, .w = 45, .h = 24, .channel = .speed,
        .font_size = 20, .color = "#969ba5", .@"align" = .left,
    }));
    try widgets.append(allocator, w(layout.Widget.defaults(.value), .{
        .x = 830, .y = 350, .w = 160, .h = 72, .channel = .speed,
        .font_size = 72, .color = "#ffffff", .@"align" = .left,
    }));
    try widgets.append(allocator, w(layout.Widget.defaults(.text), .{
        .x = 785, .y = 435, .w = 45, .h = 24, .text = "RPM",
        .font_size = 20, .color = "#969ba5", .@"align" = .left,
    }));
    try widgets.append(allocator, w(layout.Widget.defaults(.value), .{
        .x = 830, .y = 440, .w = 160, .h = 72, .channel = .rpm,
        .font_size = 72, .color = "#ffffff", .@"align" = .left,
    }));
    // Lap panel (built from Text + Value widgets).
    {
        const lap_rows = [_]struct { title: []const u8, ch: tel.Channel, y: f32, label_col: []const u8 }{
            .{ .title = "BEST LAP", .ch = .lap_best, .y = 80, .label_col = "#969ba5" },
            .{ .title = "LAST LAP", .ch = .lap_last, .y = 80 + 86.67, .label_col = "#64c8ff" },
            .{ .title = "CURRENT LAP", .ch = .lap_current, .y = 80 + 173.34, .label_col = "#64c8ff" },
        };
        for (lap_rows) |row| {
            try widgets.append(allocator, w(layout.Widget.defaults(.text), .{
                .x = 784, .y = row.y + 8, .w = 230, .h = 24, .text = row.title,
                .font_size = 20, .color = row.label_col, .@"align" = .left, .valign = .top,
            }));
            try widgets.append(allocator, w(layout.Widget.defaults(.value), .{
                .x = 784, .y = row.y + 20, .w = 230, .h = 55, .channel = row.ch,
                .font_size = 55, .color = "#ffffff", .@"align" = .right, .valign = .top,
                .fill = "#00000000",
            }));
        }
    }

    try widgets.append(allocator, w(layout.Widget.defaults(.waiting), .{
        .x = 190, .y = 530, .w = 700, .h = 55,
        .text = "WAITING FOR TELEMETRY", .font_size = 55, .color = "#969ba5",
    }));
    try widgets.append(allocator, w(layout.Widget.defaults(.text), .{
        .x = 870, .y = 5, .w = 140, .h = 24, .text = "v1.0.0 VK Racing",
        .font_size = 20, .color = "#969ba5", .@"align" = .left,
    }));

    for (widgets.items, 0..) |*item, i| item.id = @intCast(i + 1);

    return .{
        .schema = layout.schema_version,
        .id = fh6_track_id,
        .name = "FH6 Track",
        .width = 1024,
        .height = 600,
        .background = "#06070a",
        .scale = .fit,
        .widgets = try widgets.toOwnedSlice(allocator),
    };
}

pub fn get(allocator: std.mem.Allocator, id: []const u8) !?layout.Layout {
    if (std.mem.eql(u8, id, acr_rally_id)) return try acrLayout(allocator);
    if (std.mem.eql(u8, id, fh6_track_id)) return try fh6Layout(allocator);
    return null;
}

/// Writes any missing built-in layout files into `data/layouts/`.
pub fn ensureFiles(allocator: std.mem.Allocator, store: *const @import("paths.zig").Store) !void {
    const ids = [_][]const u8{ acr_rally_id, fh6_track_id };
    for (ids) |id| {
        const rel = try std.fmt.allocPrint(allocator, "layouts/{s}{s}", .{ id, layout.file_suffix });
        defer allocator.free(rel);
        if (store.exists(rel)) continue;
        var lay = (try get(allocator, id)).?;
        _ = &lay;
        const bytes = try layout.save(allocator, &lay);
        defer allocator.free(bytes);
        store.writeAtomic(rel, bytes) catch {};
    }
}

test "builtin layouts validate" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const acr = try acrLayout(a);
    try layout.validate(acr);
    try std.testing.expect(acr.widgets.len > 10);
    const fh6 = try fh6Layout(a);
    try layout.validate(fh6);
    try std.testing.expect(fh6.widgets.len > 10);
    _ = tel.nan;
}
