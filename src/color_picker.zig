//! Custom HSV + Occupancy/Alpha color picker popup shared by the launcher and editor.
//!
//! Avoids raygui's `GuiColorPicker` (whose hue bar overflows bounds, lacks an
//! alpha/occupancy bar, and can trap `guiControlExclusiveMode` if dismissed
//! mid-drag).

const std = @import("std");
const rl = @import("raylib");
const ui_font = @import("font.zig");
const render = @import("render.zig");

pub const DragPart = enum { none, sv, hue, alpha };

pub const State = struct {
    open: bool = false,
    fresh: bool = false,
    anchor: rl.Rectangle = .{ .x = 0, .y = 0, .width = 0, .height = 0 },
    drag: DragPart = .none,
    hsv: [3]f32 = .{ 0, 0, 1 },
    alpha: f32 = 1.0,
    last_color: rl.Color = .{ .r = 255, .g = 255, .b = 255, .a = 255 },
    synced: bool = false,

    pub fn openAt(self: *State, anchor: rl.Rectangle, initial: rl.Color) void {
        self.open = true;
        self.fresh = true;
        self.anchor = anchor;
        self.drag = .none;
        self.syncFromColor(initial);
    }

    pub fn close(self: *State) void {
        self.open = false;
        self.fresh = false;
        self.drag = .none;
        self.synced = false;
    }

    pub fn syncFromColor(self: *State, c: rl.Color) void {
        const v = rl.colorToHSV(c);
        self.hsv = .{ v.x, v.y, v.z };
        self.alpha = @as(f32, @floatFromInt(c.a)) / 255.0;
        self.last_color = c;
        self.synced = true;
    }

    pub fn currentColor(self: *const State) rl.Color {
        const rgb = rl.colorFromHSV(
            std.math.clamp(self.hsv[0], 0.0, 359.99),
            std.math.clamp(self.hsv[1], 0.0, 1.0),
            std.math.clamp(self.hsv[2], 0.0, 1.0),
        );
        return .{
            .r = rgb.r,
            .g = rgb.g,
            .b = rgb.b,
            .a = @intFromFloat(@round(std.math.clamp(self.alpha, 0.0, 1.0) * 255.0)),
        };
    }
};

fn rect(x: f32, y: f32, w: f32, h: f32) rl.Rectangle {
    return .{ .x = x, .y = y, .width = w, .height = h };
}

fn colorEq(a: rl.Color, b: rl.Color) bool {
    return a.r == b.r and a.g == b.g and a.b == b.b and a.a == b.a;
}

pub fn drawCheckerboard(r: rl.Rectangle, cell: f32) void {
    const c1 = rl.Color{ .r = 0x3a, .g = 0x3f, .b = 0x4b, .a = 255 };
    const c2 = rl.Color{ .r = 0x24, .g = 0x28, .b = 0x32, .a = 255 };
    rl.drawRectangleRec(r, c2);
    const cols: usize = @intFromFloat(@ceil(r.width / cell));
    const rows: usize = @intFromFloat(@ceil(r.height / cell));
    var ry: usize = 0;
    while (ry < rows) : (ry += 1) {
        var rx: usize = 0;
        while (rx < cols) : (rx += 1) {
            if ((rx + ry) % 2 != 0) continue;
            const cx = r.x + @as(f32, @floatFromInt(rx)) * cell;
            const cy = r.y + @as(f32, @floatFromInt(ry)) * cell;
            const cw = @min(cell, r.x + r.width - cx);
            const ch = @min(cell, r.y + r.height - cy);
            if (cw > 0 and ch > 0) rl.drawRectangleRec(rect(cx, cy, cw, ch), c1);
        }
    }
}

pub fn contrastText(bg: rl.Color) rl.Color {
    const lum = 0.2126 * @as(f32, @floatFromInt(bg.r)) +
        0.7152 * @as(f32, @floatFromInt(bg.g)) +
        0.0722 * @as(f32, @floatFromInt(bg.b));
    return if (lum > 145.0)
        rl.Color{ .r = 0x0b, .g = 0x0e, .b = 0x14, .a = 255 }
    else
        rl.Color{ .r = 0xf4, .g = 0xf7, .b = 0xff, .a = 255 };
}

/// Draws and updates the popup color picker.
/// Returns a new color when modified by the user; closes `state` when dismissed.
pub fn drawPopup(
    state: *State,
    title: []const u8,
    external_color: rl.Color,
    col_panel: rl.Color,
    col_border: rl.Color,
    col_text: rl.Color,
    col_muted: rl.Color,
    col_accent: rl.Color,
) ?rl.Color {
    if (!state.open) return null;

    if (!state.synced or (state.drag == .none and !colorEq(external_color, state.last_color))) {
        state.syncFromColor(external_color);
    }

    const sw: f32 = @floatFromInt(rl.getScreenWidth());
    const sh: f32 = @floatFromInt(rl.getScreenHeight());
    const margin: f32 = 32.0;
    const pw: f32 = @min(344.0, @max(240.0, sw - margin * 2.0));
    const ph: f32 = @min(388.0, @max(260.0, sh - margin * 2.0));

    var px: f32 = state.anchor.x;
    if (px + pw > sw - margin) px = state.anchor.x - pw - 12.0;
    px = std.math.clamp(px, margin, @max(margin, sw - pw - margin));

    var py: f32 = state.anchor.y + state.anchor.height + 6.0;
    if (py + ph > sh - margin) py = state.anchor.y - ph - 6.0;
    py = std.math.clamp(py, margin, @max(margin, sh - ph - margin));

    const panel = rect(px, py, pw, ph);
    const fresh = state.fresh;
    state.fresh = false;
    const mouse = rl.getMousePosition();

    // Geometry inside popup: generous right-side Hue bar (38px) + Occupancy bar below.
    const pad: f32 = 16.0;
    const hue_w: f32 = 38.0;
    const gap: f32 = 14.0;
    const sq_w = pw - pad * 2.0 - hue_w - gap;
    const sq_h = ph - 166.0;
    const sq = rect(px + pad, py + 38.0, sq_w, sq_h);
    const hue_r = rect(sq.x + sq.width + gap, sq.y, hue_w, sq_h);

    const alpha_label_y = sq.y + sq.height + 12.0;
    const alpha_r = rect(px + pad, alpha_label_y + 22.0, pw - pad * 2.0, 24.0);
    const bottom_y = alpha_r.y + alpha_r.height + 14.0;
    const preview_r = rect(px + pad, bottom_y, 70.0, 32.0);
    const close_b = rect(px + pw - pad - 92.0, bottom_y, 92.0, 32.0);

    if (!rl.isMouseButtonDown(.left)) {
        state.drag = .none;
    }

    var changed = false;
    if (!fresh) {
        if (rl.isMouseButtonPressed(.left)) {
            const hue_hit = rect(hue_r.x - 4.0, hue_r.y - 4.0, hue_r.width + 8.0, hue_r.height + 8.0);
            const alpha_hit = rect(alpha_r.x - 4.0, alpha_r.y - 4.0, alpha_r.width + 8.0, alpha_r.height + 8.0);
            if (rl.checkCollisionPointRec(mouse, close_b)) {
                state.close();
                return null;
            } else if (rl.checkCollisionPointRec(mouse, sq)) {
                state.drag = .sv;
            } else if (rl.checkCollisionPointRec(mouse, hue_hit)) {
                state.drag = .hue;
            } else if (rl.checkCollisionPointRec(mouse, alpha_hit)) {
                state.drag = .alpha;
            } else if (!rl.checkCollisionPointRec(mouse, panel)) {
                state.close();
                return null;
            }
        }

        if (rl.isMouseButtonDown(.left) and state.drag != .none) {
            switch (state.drag) {
                .sv => {
                    const ns = std.math.clamp((mouse.x - sq.x) / sq.width, 0.0, 1.0);
                    const nv = 1.0 - std.math.clamp((mouse.y - sq.y) / sq.height, 0.0, 1.0);
                    if (@abs(ns - state.hsv[1]) > 0.0005 or @abs(nv - state.hsv[2]) > 0.0005) {
                        state.hsv[1] = ns;
                        state.hsv[2] = nv;
                        changed = true;
                    }
                },
                .hue => {
                    const nh = std.math.clamp((mouse.y - hue_r.y) / hue_r.height, 0.0, 1.0) * 359.0;
                    if (@abs(nh - state.hsv[0]) > 0.05) {
                        state.hsv[0] = nh;
                        changed = true;
                    }
                },
                .alpha => {
                    const na = std.math.clamp((mouse.x - alpha_r.x) / alpha_r.width, 0.0, 1.0);
                    if (@abs(na - state.alpha) > 0.001) {
                        state.alpha = na;
                        changed = true;
                    }
                },
                .none => {},
            }
        }
    }

    // Draw panel.
    const bg_panel = rl.Color{ .r = col_panel.r, .g = col_panel.g, .b = col_panel.b, .a = 255 };
    rl.drawRectangleRec(rect(panel.x + 3.0, panel.y + 4.0, panel.width, panel.height), .{ .r = 0, .g = 0, .b = 0, .a = 95 });
    rl.drawRectangleRec(panel, bg_panel);
    rl.drawRectangleLinesEx(panel, 1.5, col_accent);

    ui_font.drawText(title, px + pad, py + 11.0, 16, col_accent);

    // Draw SV square.
    const hue_pure = rl.colorFromHSV(state.hsv[0], 1.0, 1.0);
    rl.drawRectangleGradientH(@intFromFloat(sq.x), @intFromFloat(sq.y), @intFromFloat(sq.width), @intFromFloat(sq.height), rl.Color.white, hue_pure);
    rl.drawRectangleGradientV(@intFromFloat(sq.x), @intFromFloat(sq.y), @intFromFloat(sq.width), @intFromFloat(sq.height), .{ .r = 0, .g = 0, .b = 0, .a = 0 }, rl.Color.black);
    rl.drawRectangleLinesEx(sq, 1.0, col_border);
    const sx = sq.x + std.math.clamp(state.hsv[1], 0.0, 1.0) * sq.width;
    const sy = sq.y + (1.0 - std.math.clamp(state.hsv[2], 0.0, 1.0)) * sq.height;
    rl.drawCircleLines(@intFromFloat(sx), @intFromFloat(sy), 6.0, rl.Color.black);
    rl.drawCircleLines(@intFromFloat(sx), @intFromFloat(sy), 5.0, rl.Color.white);

    // Draw wide Hue bar (6 smooth gradient bands).
    const hue_stops = [_]rl.Color{
        .{ .r = 255, .g = 0, .b = 0, .a = 255 },
        .{ .r = 255, .g = 255, .b = 0, .a = 255 },
        .{ .r = 0, .g = 255, .b = 0, .a = 255 },
        .{ .r = 0, .g = 255, .b = 255, .a = 255 },
        .{ .r = 0, .g = 0, .b = 255, .a = 255 },
        .{ .r = 255, .g = 0, .b = 255, .a = 255 },
        .{ .r = 255, .g = 0, .b = 0, .a = 255 },
    };
    const band_h = hue_r.height / 6.0;
    for (0..6) |bi| {
        const y0 = hue_r.y + @as(f32, @floatFromInt(bi)) * band_h;
        const y1 = if (bi == 5) hue_r.y + hue_r.height else hue_r.y + @as(f32, @floatFromInt(bi + 1)) * band_h;
        rl.drawRectangleGradientV(
            @intFromFloat(hue_r.x),
            @intFromFloat(y0),
            @intFromFloat(hue_r.width),
            @max(1, @as(i32, @intFromFloat(@ceil(y1 - y0)))),
            hue_stops[bi],
            hue_stops[bi + 1],
        );
    }
    rl.drawRectangleLinesEx(hue_r, 1.0, col_border);
    const hy = hue_r.y + (std.math.clamp(state.hsv[0], 0.0, 359.0) / 359.0) * hue_r.height;
    rl.drawRectangleRec(rect(hue_r.x - 3.0, hy - 3.0, hue_r.width + 6.0, 6.0), rl.Color.white);
    rl.drawRectangleLinesEx(rect(hue_r.x - 3.0, hy - 3.0, hue_r.width + 6.0, 6.0), 1.0, rl.Color.black);

    // Draw Occupancy (Opacity) bar.
    const out_c = state.currentColor();
    const pct: i32 = @intFromFloat(@round(state.alpha * 100.0));
    var abuf: [48]u8 = undefined;
    const albl = std.fmt.bufPrint(&abuf, "Occupancy / Opacity: {d}%", .{pct}) catch "Occupancy";
    ui_font.drawText(albl, px + pad, alpha_label_y, 15, col_muted);

    drawCheckerboard(alpha_r, 6.0);
    const c_zero = rl.Color{ .r = out_c.r, .g = out_c.g, .b = out_c.b, .a = 0 };
    const c_full = rl.Color{ .r = out_c.r, .g = out_c.g, .b = out_c.b, .a = 255 };
    rl.drawRectangleGradientH(@intFromFloat(alpha_r.x), @intFromFloat(alpha_r.y), @intFromFloat(alpha_r.width), @intFromFloat(alpha_r.height), c_zero, c_full);
    rl.drawRectangleLinesEx(alpha_r, 1.0, col_border);
    const ax = alpha_r.x + std.math.clamp(state.alpha, 0.0, 1.0) * alpha_r.width;
    rl.drawRectangleRec(rect(ax - 3.0, alpha_r.y - 3.0, 6.0, alpha_r.height + 6.0), rl.Color.white);
    rl.drawRectangleLinesEx(rect(ax - 3.0, alpha_r.y - 3.0, 6.0, alpha_r.height + 6.0), 1.0, rl.Color.black);

    // Preview swatch + hex + Close button.
    drawCheckerboard(preview_r, 6.0);
    rl.drawRectangleRec(preview_r, out_c);
    rl.drawRectangleLinesEx(preview_r, 1.0, col_border);

    var hbuf: [16]u8 = undefined;
    const hex = render.formatColor(&hbuf, out_c);
    ui_font.drawText(hex, preview_r.x + preview_r.width + 10.0, bottom_y + 7.0, 17, col_text);

    const close_hover = rl.checkCollisionPointRec(mouse, close_b);
    rl.drawRectangleRec(close_b, if (close_hover) col_accent else rl.Color{ .r = col_panel.r, .g = col_panel.g, .b = col_panel.b, .a = 255 });
    rl.drawRectangleLinesEx(close_b, 1.0, if (close_hover) col_accent else col_border);
    const ctw = ui_font.textWidth("Close", 16);
    ui_font.drawText("Close", close_b.x + (close_b.width - ctw) * 0.5, close_b.y + (close_b.height - 16.0) * 0.5, 16, if (close_hover) contrastText(col_accent) else col_text);

    if (changed) {
        state.last_color = out_c;
        return out_c;
    }
    return null;
}
