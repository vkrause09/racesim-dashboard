//! UI font shared by the launcher and editor.
//!
//! raylib's built-in bitmap font looks poor in tool windows, so we load a
//! normal system UI font (Segoe UI on Windows, with falls back to Arial) or a
//! bundled `data/assets/ui.ttf` / `assets/font.ttf` when present. The same font
//! is handed to raygui so buttons, fields and labels match.

const std = @import("std");
const rl = @import("raylib");
const gui = @import("raygui");
const paths = @import("paths.zig");

const Store = paths.Store;

var g_font: rl.Font = undefined;
var g_loaded: bool = false;
var g_custom: bool = false;

fn copyToBuf(buf: []u8, s: []const u8) []const u8 {
    if (buf.len == 0) return "";
    const n = @min(s.len, buf.len - 1);
    @memcpy(buf[0..n], s[0..n]);
    buf[n] = 0;
    return buf[0..n];
}

fn resolvePath(store: *const Store, buf: []u8) []const u8 {
    const asset_candidates = [_][]const u8{ "assets/ui.ttf", "assets/font.ttf" };
    for (asset_candidates) |rel| {
        if (!store.exists(rel)) continue;
        const p = store.path(rel) catch continue;
        defer store.gpa.free(p);
        return copyToBuf(buf, p);
    }
    const system_candidates = [_][:0]const u8{
        "C:/Windows/Fonts/segoeui.ttf",
        "C:/Windows/Fonts/arial.ttf",
        "C:/Windows/Fonts/tahoma.ttf",
        "C:/Windows/Fonts/verdana.ttf",
    };
    for (system_candidates) |p| {
        if (rl.fileExists(p)) return copyToBuf(buf, p);
    }
    return "";
}

pub fn init(store: *const Store) void {
    initWithFont(store, "");
}

/// Initialise the UI font. A non-empty `override` (absolute path or path
/// relative to `data/`) takes priority over the bundled/system default.
pub fn initWithFont(store: *const Store, override: []const u8) void {
    var buf: [512]u8 = undefined;
    if (override.len > 0) {
        if (std.fs.path.isAbsolute(override)) {
            initPath(override);
        } else if (store.exists(override)) {
            const p: ?[]u8 = store.path(override) catch null;
            if (p) |pp| {
                defer store.gpa.free(pp);
                initPath(copyToBuf(&buf, pp));
            } else initPath(resolvePath(store, &buf));
        } else initPath(override);
        return;
    }
    const path = resolvePath(store, &buf);
    initPath(path);
}

pub fn initPath(path: []const u8) void {
    deinit();
    g_font = rl.getFontDefault() catch return;
    g_loaded = true;
    if (path.len == 0 or path.len >= 500) {
        gui.setFont(g_font);
        return;
    }
    var zbuf: [512]u8 = undefined;
    @memcpy(zbuf[0..path.len], path);
    zbuf[path.len] = 0;
    if (rl.loadFontEx(zbuf[0..path.len :0], 36, null)) |f| {
        g_font = f;
        g_custom = true;
        rl.setTextureFilter(f.texture, .bilinear);
    } else |_| {}
    gui.setFont(g_font);
}

pub fn deinit() void {
    if (g_loaded and g_custom) rl.unloadFont(g_font);
    g_loaded = false;
    g_custom = false;
}

pub fn drawText(text: []const u8, x: f32, y: f32, size: i32, col: rl.Color) void {
    var buf: [512]u8 = undefined;
    const n = @min(text.len, buf.len - 1);
    @memcpy(buf[0..n], text[0..n]);
    buf[n] = 0;
    if (!g_loaded) {
        rl.drawText(buf[0..n :0], @intFromFloat(x), @intFromFloat(y), size, col);
        return;
    }
    rl.drawTextEx(g_font, buf[0..n :0], .{ .x = x, .y = y }, @floatFromInt(size), 1.0, col);
}

pub fn textWidth(text: []const u8, size: i32) f32 {
    if (!g_loaded) return @as(f32, @floatFromInt(text.len)) * @as(f32, @floatFromInt(size)) * 0.55;
    var buf: [512]u8 = undefined;
    const n = @min(text.len, buf.len - 1);
    @memcpy(buf[0..n], text[0..n]);
    buf[n] = 0;
    return rl.measureTextEx(g_font, buf[0..n :0], @floatFromInt(size), 1.0).x;
}
