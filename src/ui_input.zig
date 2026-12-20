//! Custom single-line text/number input for the launcher and editor.
//!
//! raygui's text box relies on shared global state and does not play well when
//! many fields are drawn in one frame, so the UI uses this small, predictable
//! implementation instead. It supports typing, cursor movement, delete and
//! backspace, horizontal scrolling, and an optional numeric filter.

const std = @import("std");
const rl = @import("raylib");
const gui = @import("raygui");
const ui_font = @import("font.zig");

pub const TextEdit = enum { none, started, stopped };

pub var col_bg: rl.Color = .{ .r = 0x0b, .g = 0x0e, .b = 0x14, .a = 255 };
pub var col_focus_bg: rl.Color = .{ .r = 0x16, .g = 0x1c, .b = 0x28, .a = 255 };
pub var col_border: rl.Color = .{ .r = 0x30, .g = 0x3a, .b = 0x4d, .a = 255 };
pub var col_text: rl.Color = .{ .r = 0xe6, .g = 0xe9, .b = 0xef, .a = 255 };
pub var col_muted: rl.Color = .{ .r = 0x96, .g = 0x9b, .b = 0xa5, .a = 255 };
pub var col_accent: rl.Color = .{ .r = 0x64, .g = 0xc8, .b = 0xff, .a = 255 };

pub var cursor: usize = 0;
pub var sel_all: bool = false;

pub fn setColors(bg: rl.Color, focus_bg: rl.Color, border: rl.Color, text: rl.Color, muted: rl.Color, accent: rl.Color) void {
    col_bg = bg;
    col_focus_bg = focus_bg;
    col_border = border;
    col_text = text;
    col_muted = muted;
    col_accent = accent;
}

fn bufLen(buf: []const u8) usize {
    return std.mem.indexOfScalar(u8, buf, 0) orelse buf.len;
}

pub fn edit(active: anytype, field: @TypeOf(active.*), bounds: rl.Rectangle, buf: []u8, size: i32, numeric: bool) TextEdit {
    const E = @TypeOf(active.*);
    const is_editing = active.* == field;
    const mouse = rl.getMousePosition();
    var result: TextEdit = .none;

    if (is_editing) {
        if (rl.isMouseButtonPressed(.left) and !rl.checkCollisionPointRec(mouse, bounds)) {
            if (active.* == field) active.* = @as(E, @enumFromInt(0));
            result = .stopped;
        }
    } else if (!gui.isLocked() and rl.isMouseButtonPressed(.left) and rl.checkCollisionPointRec(mouse, bounds)) {
        active.* = field;
        cursor = bufLen(buf);
        sel_all = true;
        result = .started;
    }

    const editing = active.* == field;
    if (editing) {
        if (rl.isKeyPressed(.left)) {
            if (sel_all) {
                sel_all = false;
                cursor = 0;
            } else if (cursor > 0) cursor -= 1;
        }
        if (rl.isKeyPressed(.right)) {
            if (sel_all) {
                sel_all = false;
                cursor = bufLen(buf);
            } else if (cursor < bufLen(buf)) cursor += 1;
        }
        if (rl.isKeyPressed(.home)) {
            sel_all = false;
            cursor = 0;
        }
        if (rl.isKeyPressed(.end)) {
            sel_all = false;
            cursor = bufLen(buf);
        }
        if (rl.isKeyPressed(.backspace)) {
            if (sel_all) {
                buf[0] = 0;
                cursor = 0;
                sel_all = false;
            } else if (cursor > 0) {
                const len = bufLen(buf);
                if (cursor > len) cursor = len;
                var i = cursor - 1;
                while (i < len) : (i += 1) buf[i] = buf[i + 1];
                cursor -= 1;
            }
        }
        if (rl.isKeyPressed(.delete)) {
            if (sel_all) {
                buf[0] = 0;
                cursor = 0;
                sel_all = false;
            } else {
                const len = bufLen(buf);
                if (cursor < len) {
                    var i = cursor;
                    while (i < len) : (i += 1) buf[i] = buf[i + 1];
                }
            }
        }
        var ch = rl.getCharPressed();
        while (ch > 0) : (ch = rl.getCharPressed()) {
            if (ch < 32 or ch > 126) continue;
            const c: u8 = @intCast(ch);
            if (numeric) {
                if (!(std.ascii.isDigit(c) or c == '-' or c == '.' or c == ',')) continue;
            }
            if (sel_all) {
                buf[0] = 0;
                cursor = 0;
                sel_all = false;
            }
            const len = bufLen(buf);
            if (buf.len == 0 or len + 1 >= buf.len) continue;
            if (cursor > len) cursor = len;
            var i = len;
            while (i > cursor) : (i -= 1) buf[i] = buf[i - 1];
            buf[cursor] = c;
            cursor += 1;
            buf[len + 1] = 0;
        }
        if (rl.isKeyPressed(.enter) or rl.isKeyPressed(.kp_enter) or rl.isKeyPressed(.escape) or rl.isKeyPressed(.tab)) {
            if (active.* == field) active.* = @as(E, @enumFromInt(0));
            sel_all = false;
            if (result != .started) result = .stopped;
        }
    }

    const now_editing = active.* == field;
    rl.drawRectangleRec(bounds, if (now_editing) col_focus_bg else col_bg);
    rl.drawRectangleLinesEx(bounds, 1.0, if (now_editing) col_accent else col_border);

    const len = bufLen(buf);
    if (len > buf.len) return result;
    const pad: f32 = 6.0;
    const vis_w = @max(1.0, bounds.width - pad * 2.0);
    const total_w = ui_font.textWidth(buf[0..len], size);
    const cur_w = ui_font.textWidth(buf[0..@min(cursor, len)], size);
    var scroll: f32 = 0.0;
    if (now_editing) {
        if (cur_w < 0) {
            scroll = 0;
        } else if (cur_w - scroll > vis_w) {
            scroll = cur_w - vis_w;
        } else if (cur_w - scroll < 0) {
            scroll = cur_w;
        }
    }
    const max_scroll = @max(0.0, total_w - vis_w);
    scroll = std.math.clamp(scroll, 0.0, max_scroll);
    const ty = bounds.y + (bounds.height - @as(f32, @floatFromInt(size))) * 0.5 - 1.0;
    rl.beginScissorMode(@intFromFloat(bounds.x + 2), @intFromFloat(bounds.y + 1), @intFromFloat(@max(1.0, bounds.width - 4)), @intFromFloat(@max(1.0, bounds.height - 2)));
    if (now_editing and sel_all and len > 0) {
        const sw = ui_font.textWidth(buf[0..len], size);
        rl.drawRectangleRec(.{
            .x = bounds.x + pad,
            .y = bounds.y + 4,
            .width = @min(sw + 2.0, vis_w + 4.0),
            .height = bounds.height - 8,
        }, rl.Color{ .r = col_accent.r, .g = col_accent.g, .b = col_accent.b, .a = 70 });
    }
    if (len == 0 and !now_editing) {
        // Empty field: nothing to draw.
    } else {
        ui_font.drawText(buf[0..len], bounds.x + pad - scroll, ty, size, col_text);
    }
    if (now_editing and @mod(rl.getTime() * 2.0, 1.0) < 0.55) {
        const cx = bounds.x + pad + cur_w - scroll;
        rl.drawRectangleRec(.{ .x = cx, .y = bounds.y + 4, .width = 2, .height = bounds.height - 8 }, col_accent);
    }
    rl.endScissorMode();
    return result;
}
