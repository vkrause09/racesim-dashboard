//! All raylib/raygui UI: mode dispatch, dashboard runtime, telemetry probe,
//! launcher, and widget editor.

const std = @import("std");
const builtin = @import("builtin");
const rl = @import("raylib");
const gui = @import("raygui");

const tel = @import("telemetry.zig");
const units = @import("units.zig");
const config = @import("config.zig");
const layout = @import("layout.zig");
const paths = @import("paths.zig");
const render = @import("render.zig");
const backend = @import("backend.zig");
const builtins = @import("builtins.zig");
const demo_backend = @import("backends/demo.zig");
const editor = @import("editor.zig");
const ui_font = @import("font.zig");
const ui_input = @import("ui_input.zig");
const color_picker = @import("color_picker.zig");

const Store = paths.Store;

// ---------------------------------------------------------------------------
// Small helpers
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

const StrBuf = struct {
    data: [2048]u8 = undefined,
    len: usize = 0,

    fn init(self: *StrBuf) void {
        self.len = 0;
        self.data[0] = 0;
    }

    fn add(self: *StrBuf, s: []const u8) void {
        const room = self.data.len - 1 - self.len;
        const n = @min(room, s.len);
        @memcpy(self.data[self.len .. self.len + n], s[0..n]);
        self.len += n;
        self.data[self.len] = 0;
    }

    fn addFmt(self: *StrBuf, comptime fmt: []const u8, args: anytype) void {
        var tmp: [256]u8 = undefined;
        const s = std.fmt.bufPrint(&tmp, fmt, args) catch "";
        self.add(s);
    }

    fn sep(self: *StrBuf) void {
        if (self.len > 0) self.add(";");
    }

    fn z(self: *StrBuf) [:0]const u8 {
        return self.data[0..self.len :0];
    }
};

fn fmtZ(buf: []u8, comptime fmt: []const u8, args: anytype) [:0]const u8 {
    if (buf.len == 0) return "";
    const s = std.fmt.bufPrint(buf[0 .. buf.len - 1], fmt, args) catch "";
    buf[s.len] = 0;
    return buf[0..s.len :0];
}

fn printOut(io: std.Io, msg: []const u8) void {
    std.Io.File.stdout().writeStreamingAll(io, msg) catch {};
}

fn printErr(io: std.Io, msg: []const u8) void {
    std.Io.File.stderr().writeStreamingAll(io, msg) catch {};
}

fn fail(io: std.Io, comptime fmt: []const u8, args: anytype) noreturn {
    var buf: [512]u8 = undefined;
    const msg = std.fmt.bufPrint(&buf, "simdash: " ++ fmt ++ "\n", args) catch "simdash: error\n";
    printErr(io, msg);
    std.process.exit(1);
}

fn numFmt(buf: []u8, v: f32, decimals: u8) []const u8 {
    if (!tel.isSet(v)) return "--";
    return render.fmtNum(buf, v, decimals);
}

// ---------------------------------------------------------------------------
// Win32 process helpers (status / single instance / stop button)
// ---------------------------------------------------------------------------

extern "kernel32" fn OpenProcess(dwDesiredAccess: u32, bInheritHandle: i32, dwProcessId: u32) ?*anyopaque;
extern "kernel32" fn GetExitCodeProcess(hProcess: ?*anyopaque, lpExitCode: *u32) i32;
extern "kernel32" fn CloseHandle(hObject: ?*anyopaque) i32;
extern "kernel32" fn TerminateProcess(hProcess: ?*anyopaque, uExitCode: u32) i32;
extern "kernel32" fn GetCurrentProcessId() u32;

const still_active: u32 = 259;
const process_terminate: u32 = 0x0001;
const process_query_limited: u32 = 0x1000;

fn processAlive(pid: u32) bool {
    if (pid == 0) return false;
    const h = OpenProcess(process_query_limited, 0, pid) orelse return false;
    defer _ = CloseHandle(h);
    var code: u32 = 0;
    if (GetExitCodeProcess(h, &code) == 0) return false;
    return code == still_active;
}

fn terminateProcess(pid: u32) bool {
    if (pid == 0) return false;
    const h = OpenProcess(process_terminate | process_query_limited, 0, pid) orelse return false;
    defer _ = CloseHandle(h);
    return TerminateProcess(h, 1) != 0;
}

fn currentPid() u32 {
    return GetCurrentProcessId();
}

// ---------------------------------------------------------------------------
// Status heartbeat file
// ---------------------------------------------------------------------------

const Status = struct {
    pid: u32 = 0,
    profile: []const u8 = "",
    layout: []const u8 = "",
    backend: []const u8 = "",
    connected: bool = false,
    race_on: ?bool = null,
    stamp_ms: u64 = 0,
    started_ms: u64 = 0,
};

fn readStatus(store: *const Store, arena: std.mem.Allocator) ?Status {
    const bytes = store.readAlloc("logs/status.json", 64 * 1024) catch return null;
    defer store.gpa.free(bytes);
    return std.json.parseFromSliceLeaky(Status, arena, bytes, .{
        .ignore_unknown_fields = true,
        .allocate = .alloc_always,
    }) catch null;
}

fn writeStatus(store: *const Store, status: Status) void {
    var out: std.Io.Writer.Allocating = .init(store.gpa);
    defer out.deinit();
    std.json.Stringify.value(status, .{ .whitespace = .indent_2 }, &out.writer) catch return;
    const bytes = out.toOwnedSlice() catch return;
    defer store.gpa.free(bytes);
    store.writeAtomic("logs/status.json", bytes) catch {};
}

fn clearOwnStatus(store: *const Store, pid: u32) void {
    var arena = std.heap.ArenaAllocator.init(store.gpa);
    defer arena.deinit();
    if (readStatus(store, arena.allocator())) |st| {
        if (st.pid == pid) {
            const p = store.path("logs/status.json") catch return;
            defer store.gpa.free(p);
            std.Io.Dir.cwd().deleteFile(store.io, p) catch {};
        }
    }
}

fn loadConfigSafe(store: *const Store, arena: std.mem.Allocator) config.Config {
    return config.load(store, arena) catch |err| {
        if (err != error.FileNotFound) {
            var buf: [256]u8 = undefined;
            const msg = std.fmt.bufPrint(&buf, "simdash: could not read config ({s}); using defaults\n", .{@errorName(err)}) catch "";
            printErr(store.io, msg);
        }
        return config.defaultConfig(arena) catch config.Config{};
    };
}

// ---------------------------------------------------------------------------
// Layout lookup + scanning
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

fn loadLayoutWithFallback(store: *const Store, arena: std.mem.Allocator, spec: []const u8, game: config.Game) layout.Layout {
    if (loadLayoutSpec(store, arena, spec)) |l| return l else |_| {}
    const fallback_id = game.defaultLayout();
    if (builtins.get(arena, fallback_id)) |maybe| {
        if (maybe) |l| return l;
    } else |_| {}
    return builtins.acrLayout(arena) catch .{};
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

fn resolveFont(store: *const Store, profile_font: []const u8) ![]u8 {
    const gpa = store.gpa;
    if (profile_font.len > 0) {
        if (std.fs.path.isAbsolute(profile_font)) return gpa.dupe(u8, profile_font);
        if (store.exists(profile_font)) return store.path(profile_font);
        return gpa.dupe(u8, profile_font);
    }
    if (store.exists("assets/font.ttf")) return store.path("assets/font.ttf");
    if (rl.fileExists("C:/Windows/Fonts/arialbd.ttf")) return gpa.dupe(u8, "C:/Windows/Fonts/arialbd.ttf");
    return gpa.dupe(u8, "");
}

fn guiExePath(io: std.Io, allocator: std.mem.Allocator) ![]u8 {
    const cur = try paths.exePath(io, allocator);
    if (std.mem.endsWith(u8, cur, "simdash-console.exe")) {
        const dir = std.fs.path.dirname(cur) orelse return cur;
        const sibling = try std.fs.path.join(allocator, &.{ dir, "simdash.exe" });
        std.Io.Dir.cwd().access(io, sibling, .{}) catch return cur;
        allocator.free(cur);
        return sibling;
    }
    return cur;
}

fn spawnDetached(io: std.Io, allocator: std.mem.Allocator, argv: []const []const u8) !void {
    const child = try std.process.spawn(io, .{ .argv = argv });
    if (child.id) |h| _ = CloseHandle(h);
    _ = allocator;
}

// ---------------------------------------------------------------------------
// Theme-aware raygui style
// ---------------------------------------------------------------------------

var col_bg = rl.Color{ .r = 0x0e, .g = 0x11, .b = 0x17, .a = 255 };
var col_panel = rl.Color{ .r = 0x15, .g = 0x19, .b = 0x21, .a = 255 };
var col_border = rl.Color{ .r = 0x28, .g = 0x30, .b = 0x3e, .a = 255 };
var col_text = rl.Color{ .r = 0xe6, .g = 0xe9, .b = 0xef, .a = 255 };
var col_muted = rl.Color{ .r = 0x96, .g = 0x9b, .b = 0xa5, .a = 255 };
var col_accent = rl.Color{ .r = 0x64, .g = 0xc8, .b = 0xff, .a = 255 };
var col_good = rl.Color{ .r = 0x3f, .g = 0xd4, .b = 0x7f, .a = 255 };
var col_bad = rl.Color{ .r = 0xff, .g = 0x6b, .b = 0x6b, .a = 255 };

fn hexColor(v: u32) i32 {
    return @bitCast(v);
}

fn toHex(c: rl.Color) u32 {
    return (@as(u32, c.r) << 24) | (@as(u32, c.g) << 16) | (@as(u32, c.b) << 8) | c.a;
}

fn mixHex(a: rl.Color, b: rl.Color, t: f32) rl.Color {
    const k = std.math.clamp(t, 0, 1);
    const lerp = struct {
        fn f(x: u8, y: u8, q: f32) u8 {
            return @intFromFloat(@as(f32, @floatFromInt(x)) + (@as(f32, @floatFromInt(y)) - @as(f32, @floatFromInt(x))) * q);
        }
    }.f;
    return .{ .r = lerp(a.r, b.r, k), .g = lerp(a.g, b.g, k), .b = lerp(a.b, b.b, k), .a = 255 };
}

fn colorOr(s: []const u8, fallback: rl.Color) rl.Color {
    return render.parseColor(s) orelse fallback;
}

fn applyTheme(theme: config.Theme) void {
    // Fall back to the current colour while a hex value is being typed, so a
    // partially entered value does not flash to another colour.
    col_bg = colorOr(theme.bg, col_bg);
    col_panel = colorOr(theme.panel, col_panel);
    col_border = colorOr(theme.border, col_border);
    col_text = colorOr(theme.text, col_text);
    col_muted = colorOr(theme.muted, col_muted);
    col_accent = colorOr(theme.accent, col_accent);
    col_good = colorOr(theme.good, col_good);
    col_bad = colorOr(theme.bad, col_bad);
    applyUiStyle();
}

fn applyUiStyle() void {
    @setEvalBranchQuota(200000);
    const field_bg = mixHex(col_bg, col_panel, 0.55);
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

// ---------------------------------------------------------------------------
// Text input helpers
// ---------------------------------------------------------------------------

const TextEdit = enum { none, started, stopped };

fn textField(active: anytype, field: @TypeOf(active.*), bounds: rl.Rectangle, buf: []u8) TextEdit {
    const r = ui_input.edit(active, field, bounds, buf, 18, false);
    return switch (r) {
        .none => .none,
        .started => .started,
        .stopped => .stopped,
    };
}

/// Persistent buffer state for an integer text field.
const IntField = struct {
    buf: [40]u8 = @splat(0),
    value: i32 = 0,
    synced: bool = false,
};

fn intField(active: anytype, field: @TypeOf(active.*), bounds: rl.Rectangle, state: *IntField, value: i32, min: i32, max: i32) ?i32 {
    const editing = active.* == field;
    if (!editing and (!state.synced or state.value != value)) {
        const s = std.fmt.bufPrint(state.buf[0 .. state.buf.len - 1], "{d}", .{value}) catch "";
        state.buf[s.len] = 0;
        state.value = value;
        state.synced = true;
    }
    const res = ui_input.edit(active, field, bounds, &state.buf, 18, true);
    const txt = bufStr(&state.buf);
    var out: ?i32 = null;
    if (txt.len > 0) {
        if (std.fmt.parseInt(i32, txt, 10)) |v| {
            const cl = std.math.clamp(v, min, max);
            state.value = cl;
            state.synced = true;
            out = cl;
        } else |_| {}
    }
    if (res == .stopped) state.synced = false;
    return out;
}

fn fitFontPx(s: []const u8, max_w: f32, size: i32) i32 {
    var sz: i32 = size;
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
    drawCenteredFitted(text, bounds, 17, if (locked) col_muted else col_text);
    return hover and rl.isMouseButtonPressed(.left);
}

fn checkBoxZ(bounds: rl.Rectangle, text: []const u8, checked: *bool) bool {
    if (bounds.width <= 2.0 or bounds.height <= 2.0) return false;
    const locked = gui.isLocked();
    const box = rect(bounds.x, bounds.y, bounds.height, bounds.height);
    var hit = box;
    hit.width += 8.0 + ui_font.textWidth(text, 18);
    const hover = !locked and rl.checkCollisionPointRec(rl.getMousePosition(), hit);
    const bg = if (checked.*)
        col_accent
    else if (hover)
        mixHex(col_panel, col_accent, 0.16)
    else
        mixHex(col_bg, col_panel, 0.55);
    rl.drawRectangleRec(box, bg);
    rl.drawRectangleLinesEx(box, 1.0, if (checked.* or hover) col_accent else mixHex(col_border, col_text, 0.12));
    if (checked.*) {
        const pad = box.width * 0.26;
        const t = 2.5;
        rl.drawLineEx(.{ .x = box.x + pad, .y = box.y + box.height * 0.52 }, .{ .x = box.x + box.width * 0.44, .y = box.y + box.height - pad }, t, color_picker.contrastText(col_accent));
        rl.drawLineEx(.{ .x = box.x + box.width * 0.44, .y = box.y + box.height - pad }, .{ .x = box.x + box.width - pad, .y = box.y + pad }, t, color_picker.contrastText(col_accent));
    }
    ui_font.drawText(text, box.x + box.width + 8.0, box.y + (box.height - 20.0) * 0.5 - 1.0, 18, if (locked) col_muted else col_text);
    if (!locked and hover and rl.isMouseButtonPressed(.left)) {
        checked.* = !checked.*;
        return true;
    }
    return false;
}

fn rect(x: f32, y: f32, w: f32, h: f32) rl.Rectangle {
    return .{ .x = x, .y = y, .width = w, .height = h };
}

fn drawPanel(x: f32, y: f32, w: f32, h: f32, col: rl.Color) void {
    rl.drawRectangleRec(rect(x, y, w, h), col);
}

fn drawText(s: []const u8, x: i32, y: i32, size: i32, col: rl.Color) void {
    ui_font.drawText(s, @floatFromInt(x), @floatFromInt(y), size, col);
}

fn textWidth(s: []const u8, size: i32) i32 {
    return @intFromFloat(ui_font.textWidth(s, size));
}

// ===========================================================================
// Probe mode
// ===========================================================================

fn modeProbe(init: std.process.Init, profile_id: []const u8) !void {
    const io = init.io;
    const arena = init.arena.allocator();
    var store = Store.init(io, init.gpa) catch |err| fail(io, "cannot prepare data dir: {s}", .{@errorName(err)});
    defer store.deinit();
    builtins.ensureFiles(arena, &store) catch {};

    const cfg = loadConfigSafe(&store, arena);
    const prof = cfg.find(profile_id) orelse fail(io, "unknown profile '{s}'", .{profile_id});

    var be = backend.Backend.init(io, init.gpa, .{
        .game = prof.game,
        .host = prof.telemetry.host,
        .port = prof.telemetry.port,
        .only_racing = prof.telemetry.only_racing,
    }) catch |err| fail(io, "backend init failed: {s}", .{@errorName(err)});
    defer be.deinit();

    printOut(io, "simdash probe — Ctrl+C to stop\n");
    var t: tel.Telemetry = .{};
    var line_no: u64 = 0;
    while (true) {
        be.poll(&t);
        var buf: [1024]u8 = undefined;
        var s1: [32]u8 = undefined;
        var s2: [32]u8 = undefined;
        var s3: [32]u8 = undefined;
        var s4: [32]u8 = undefined;
        const now = std.Io.Timestamp.now(io, .awake).toMilliseconds();
        const line = std.fmt.bufPrint(&buf, "[{d}] {s} conn={} race={any} src={s} | spd={s}km/h rpm={s} gear={d} thr={s} brk={s} | lap={s}s last={s} best={s} delta={s} | pos={d} lap#={d} prog={s}\n", .{
            line_no,
            be.name(),
            t.connected,
            t.race_on,
            t.source,
            numFmt(&s1, t.speed_kmh, 1),
            numFmt(&s2, t.rpm, 0),
            t.gear.value,
            numFmt(&s3, t.throttle, 2),
            numFmt(&s4, t.brake, 2),
            numFmt(&s1, t.lap_current_s, 3),
            numFmt(&s2, t.lap_last_s, 3),
            numFmt(&s3, t.lap_best_s, 3),
            numFmt(&s4, t.delta_s, 3),
            t.position,
            t.lap_number,
            numFmt(&s1, t.progress, 2),
        }) catch "";
        line_no += 1;
        printOut(io, line);

        if (be.forzaBackend()) |fb| {
            if (fb.latestRaw()) |p| {
                var raw_buf: [512]u8 = undefined;
                var f1: [32]u8 = undefined;
                var f2: [32]u8 = undefined;
                const raw = std.fmt.bufPrint(&raw_buf, "    raw fh6: race_on={d} gear_byte={d} rpm={s} mps={s} fuel={s} boost={s} pos={d} lap={d}\n", .{
                    p.is_race_on,
                    p.gear,
                    numFmt(&f1, p.current_engine_rpm, 0),
                    numFmt(&f2, p.speed_mps, 2),
                    numFmt(&f1, p.fuel, 2),
                    numFmt(&f2, p.boost, 2),
                    p.race_position,
                    p.lap_number,
                }) catch "";
                printOut(io, raw);
            }
        }
        _ = now;
        std.Io.sleep(io, std.Io.Duration.fromMilliseconds(100), .awake) catch {};
    }
}

// ===========================================================================
// Dashboard runtime
// ===========================================================================

fn modeRun(init: std.process.Init, profile_id: []const u8) !void {
    const io = init.io;
    const arena = init.arena.allocator();
    var store = Store.init(io, init.gpa) catch |err| fail(io, "cannot prepare data dir: {s}", .{@errorName(err)});
    defer store.deinit();
    builtins.ensureFiles(arena, &store) catch {};

    const cfg = loadConfigSafe(&store, arena);
    const prof = cfg.find(profile_id) orelse fail(io, "unknown profile '{s}'", .{profile_id});

    // Single running dashboard: stop any previous instance recorded in the status file.
    const my_pid = currentPid();
    if (readStatus(&store, arena)) |st| {
        if (st.pid != 0 and st.pid != my_pid and processAlive(st.pid)) {
            _ = terminateProcess(st.pid);
            std.Io.sleep(io, std.Io.Duration.fromMilliseconds(120), .awake) catch {};
        }
    }

    var be_opt: ?backend.Backend = null;
    if (backend.Backend.init(io, init.gpa, .{
        .game = prof.game,
        .host = prof.telemetry.host,
        .port = prof.telemetry.port,
        .only_racing = prof.telemetry.only_racing,
    })) |b| {
        be_opt = b;
    } else |err| {
        var eb: [256]u8 = undefined;
        printErr(io, std.fmt.bufPrint(&eb, "simdash: backend init failed: {s}\n", .{@errorName(err)}) catch "");
    }
    defer if (be_opt) |*b| b.deinit();

    const disp = prof.display;
    rl.setConfigFlags(.{
        .window_resizable = false,
        .window_topmost = disp.always_on_top,
        .borderless_windowed_mode = disp.borderless,
        .vsync_hint = true,
    });
    var title_buf: [160]u8 = undefined;
    rl.initWindow(disp.width, disp.height, fmtZ(&title_buf, "simdash - {s}", .{prof.name}));
    defer rl.closeWindow();

    const mc = rl.getMonitorCount();
    var mon: i32 = disp.monitor;
    if (mon < 0) {
        mon = 0;
        if (mc > 1) {
            var best_y: f32 = -999999;
            var i: i32 = 0;
            while (i < mc) : (i += 1) {
                const p = rl.getMonitorPosition(i);
                if (p.y > best_y) {
                    best_y = p.y;
                    mon = i;
                }
            }
        }
    }
    if (mc > 0) {
        if (mon >= mc) mon = mc - 1;
        if (mc > 1) rl.setWindowMonitor(mon);
    }
    if (disp.x != null or disp.y != null) {
        const base = if (mc > 0) rl.getMonitorPosition(mon) else rl.Vector2{ .x = 0, .y = 0 };
        const px = disp.x orelse @as(i32, @intFromFloat(base.x));
        const py = disp.y orelse @as(i32, @intFromFloat(base.y));
        rl.setWindowPosition(px, py);
    }
    if (disp.fps > 0) rl.setTargetFPS(disp.fps);
    if (disp.hide_cursor) rl.hideCursor();

    // Layout.
    var layout_arena = std.heap.ArenaAllocator.init(init.gpa);
    defer layout_arena.deinit();
    const la = layout_arena.allocator();
    const lay = loadLayoutWithFallback(&store, la, prof.layout, prof.game);

    // Renderer.
    const font_path = resolveFont(&store, prof.font) catch init.gpa.dupe(u8, "") catch "";
    defer if (font_path.len > 0 or true) init.gpa.free(font_path);
    var rend = render.Renderer.init(init.gpa, font_path, store.data_dir) catch |err| fail(io, "renderer init failed: {s}", .{@errorName(err)});
    defer rend.deinit();
    const unit_cfg: units.Units = .{ .system = prof.units };

    const pid = my_pid;
    const started_ms: u64 = @intFromFloat(@max(0.0, rl.getTime() * 1000.0));
    var last_status: f64 = -10.0;
    var t: tel.Telemetry = .{};

    while (!rl.windowShouldClose()) {
        const now = rl.getTime();
        const tick_ms: u32 = @truncate(@as(u64, @intFromFloat(@min(@max(now, 0.0) * 1000.0, 4_000_000_000.0))));

        if (be_opt) |*b| {
            b.poll(&t);
        } else {
            t.connected = false;
        }

        if (now - last_status >= 0.5) {
            last_status = now;
            writeStatus(&store, .{
                .pid = pid,
                .profile = prof.id,
                .layout = lay.id,
                .backend = if (be_opt) |*b| b.name() else "",
                .connected = t.connected,
                .race_on = t.race_on,
                .stamp_ms = tick_ms,
                .started_ms = started_ms,
            });
        }

        if (rl.isKeyPressed(.escape)) break;

        rl.beginDrawing();
        rl.clearBackground(render.color(lay.background));
        rend.draw(&lay, t, unit_cfg, rect(0, 0, @floatFromInt(rl.getScreenWidth()), @floatFromInt(rl.getScreenHeight())), tick_ms);
        rl.endDrawing();
    }

    clearOwnStatus(&store, pid);
}

// ===========================================================================
// Launcher
// ===========================================================================

const ActiveField = enum {
    none,
    name,
    id,
    layout,
    font,
    host,
    game_exe,
    port,
    fps,
    width,
    height,
    aspect_w,
    aspect_h,
    pos_x,
    pos_y,
    theme_font,
    theme_bg,
    theme_panel,
    theme_border,
    theme_text,
    theme_muted,
    theme_accent,
    theme_good,
    theme_bad,
};

const theme_fields = [_]ActiveField{
    .theme_bg,   .theme_panel,  .theme_border, .theme_text,
    .theme_muted, .theme_accent, .theme_good,   .theme_bad,
};

const theme_labels = [_][]const u8{
    "Background", "Panel", "Border", "Text", "Muted", "Accent", "Good", "Bad",
};

const PickKind = enum { none, game, units, layout, monitor };

const PickerState = struct {
    open: bool = false,
    kind: PickKind = .none,
    anchor: rl.Rectangle = .{ .x = 0, .y = 0, .width = 0, .height = 0 },
    filter: [128]u8 = @splat(0),
    filter_len: usize = 0,
    fresh: bool = false,
    sel: usize = 0,
    scroll: f32 = 0,
    matches: [64]usize = @splat(0),
    match_count: usize = 0,
};

const ThemePreset = struct {
    name: []const u8,
    bg: []const u8,
    panel: []const u8,
    border: []const u8,
    text: []const u8,
    muted: []const u8,
    accent: []const u8,
    good: []const u8,
    bad: []const u8,
};

const theme_presets = [_]ThemePreset{
    .{ .name = "Default", .bg = "#0e1117", .panel = "#151921", .border = "#28303e", .text = "#e6e9ef", .muted = "#969ba5", .accent = "#64c8ff", .good = "#3fd47f", .bad = "#ff6b6b" },
    .{ .name = "Midnight", .bg = "#070a12", .panel = "#0d1320", .border = "#1e2b44", .text = "#dbe7ff", .muted = "#8494b8", .accent = "#7c9cff", .good = "#4ade80", .bad = "#fb7185" },
    .{ .name = "Light", .bg = "#eef1f6", .panel = "#ffffff", .border = "#c9d2e0", .text = "#111827", .muted = "#5b667a", .accent = "#2563eb", .good = "#15803d", .bad = "#dc2626" },
    .{ .name = "Amber", .bg = "#120e08", .panel = "#1c160c", .border = "#3a2c16", .text = "#f5e6c8", .muted = "#b39a70", .accent = "#ffb347", .good = "#7ddc7d", .bad = "#ff6b6b" },
};

fn ciContains(hay: []const u8, needle: []const u8) bool {
    if (needle.len == 0) return true;
    if (needle.len > hay.len) return false;
    var i: usize = 0;
    while (i + needle.len <= hay.len) : (i += 1) {
        var ok = true;
        for (needle, 0..) |nc, j| {
            if (std.ascii.toLower(hay[i + j]) != std.ascii.toLower(nc)) {
                ok = false;
                break;
            }
        }
        if (ok) return true;
    }
    return false;
}

fn drawFit(s: []const u8, x: f32, y: f32, size: i32, max_w: f32, col: rl.Color) void {
    if (max_w <= 4.0) return;
    if (ui_font.textWidth(s, size) <= max_w) {
        ui_font.drawText(s, x, y, size, col);
        return;
    }
    var buf: [600]u8 = undefined;
    var end = @min(s.len, buf.len - 4);
    while (end > 0) {
        end -= 1;
        var n = end;
        while (n > 0 and (s[n] & 0xC0) == 0x80) n -= 1;
        @memcpy(buf[0..n], s[0..n]);
        buf[n] = '.';
        buf[n + 1] = '.';
        buf[n + 2] = '.';
        if (ui_font.textWidth(buf[0 .. n + 3], size) <= max_w) {
            ui_font.drawText(buf[0 .. n + 3], x, y, size, col);
            return;
        }
    }
}

fn labelText(s: []const u8, x: f32, y: f32, h: f32, col: rl.Color) void {
    ui_font.drawText(s, x, y + (h - 20.0) * 0.5 - 1.0, 18, col);
}

fn drawStaticBox(bounds: rl.Rectangle, text: []const u8) void {
    rl.drawRectangleRec(bounds, mixHex(col_bg, col_panel, 0.35));
    rl.drawRectangleLinesEx(bounds, 1.0, mixHex(col_border, col_bg, 0.35));
    ui_font.drawText(text, bounds.x + 8.0, bounds.y + (bounds.height - 20.0) * 0.5 - 1.0, 18, col_muted);
}

const Launcher = struct {
    io: std.Io,
    gpa: std.mem.Allocator,
    arena: std.mem.Allocator,
    store: *Store,
    cfg: config.Config,
    selected: usize = 0,
    tab: u8 = 0,

    layouts: [][]const u8 = &.{},
    layout_combo: i32 = 0,
    layout_combo_seen: i32 = 0,

    active: ActiveField = .none,
    name_buf: [128]u8 = @splat(0),
    id_buf: [64]u8 = @splat(0),
    layout_buf: [128]u8 = @splat(0),
    font_buf: [256]u8 = @splat(0),
    host_buf: [64]u8 = @splat(0),
    exe_buf: [256]u8 = @splat(0),
    theme_font_buf: [256]u8 = @splat(0),
    theme_col_bufs: [8][16]u8 = @splat(@splat(0)),

    port_f: IntField = .{},
    fps_f: IntField = .{},
    width_f: IntField = .{},
    height_f: IntField = .{},
    aspect_w_f: IntField = .{},
    aspect_h_f: IntField = .{},
    posx_f: IntField = .{},
    posy_f: IntField = .{},

    pick: PickerState = .{},
    cp: color_picker.State = .{},
    color_idx: usize = 0,
    color_hex_bufs: [8][16]u8 = @splat(@splat(0)),
    status_bufs: [3][160]u8 = @splat(@splat(0)),
    applied_font: []const u8 = "",
    theme_apply: bool = false,
    want_quit: bool = false,

    dirty: bool = false,
    msg_buf: [256]u8 = @splat(0),
    msg_error: bool = false,

    status: ?Status = null,
    status_timer: f64 = -10.0,
    list_scroll: i32 = 0,

    fn create(init_proc: std.process.Init, store: *Store) !Launcher {
        const arena = init_proc.arena.allocator();
        const cfg = loadConfigSafe(store, arena);
        var self: Launcher = .{
            .io = init_proc.io,
            .gpa = init_proc.gpa,
            .arena = arena,
            .store = store,
            .cfg = cfg,
        };
        self.layouts = scanLayouts(store, arena);
        if (self.cfg.profiles.len > 0) {
            if (self.cfg.findIndex(self.cfg.active)) |idx| self.selected = idx;
        }
        self.syncFromProfile();
        return self;
    }

    fn profile(self: *Launcher) *config.Profile {
        return &self.cfg.profiles[self.selected];
    }

    fn syncFromProfile(self: *Launcher) void {
        self.active = .none;
        self.pick.open = false;
        self.pick.kind = .none;
        self.cp.close();
        ui_input.sel_all = false;
        self.width_f.synced = false;
        self.height_f.synced = false;
        self.aspect_w_f.synced = false;
        self.aspect_h_f.synced = false;
        self.port_f.synced = false;
        self.fps_f.synced = false;
        self.posx_f.synced = false;
        self.posy_f.synced = false;
        if (self.cfg.profiles.len == 0) return;
        const p = self.profile();
        setBuf(&self.name_buf, p.name);
        setBuf(&self.id_buf, p.id);
        setBuf(&self.layout_buf, p.layout);
        setBuf(&self.font_buf, p.font);
        setBuf(&self.host_buf, p.telemetry.host);
        setBuf(&self.exe_buf, p.game_exe);
        self.layout_combo_seen = self.layoutIndex(p.layout);
        self.layout_combo = self.layout_combo_seen;
    }

    fn syncThemeBuffers(self: *Launcher) void {
        if (self.active != .theme_font) setBuf(&self.theme_font_buf, self.cfg.theme.font);
        for (0..8) |i| {
            if (self.active != theme_fields[i]) setBuf(&self.theme_col_bufs[i], self.themeColorPtr(i).*);
        }
    }

    fn layoutIndex(self: *Launcher, spec: []const u8) i32 {
        for (self.layouts, 0..) |name, i| {
            if (std.mem.eql(u8, name, spec)) return @intCast(i);
        }
        return -1;
    }

    fn layoutInList(self: *Launcher, spec: []const u8) bool {
        return self.layoutIndex(spec) >= 0;
    }

    fn setMsg(self: *Launcher, is_error: bool, comptime fmt: []const u8, args: anytype) void {
        const s = std.fmt.bufPrint(self.msg_buf[0 .. self.msg_buf.len - 1], fmt, args) catch "";
        self.msg_buf[s.len] = 0;
        self.msg_error = is_error;
    }

    fn refreshLayouts(self: *Launcher) void {
        self.layouts = scanLayouts(self.store, self.arena);
        if (self.cfg.profiles.len > 0) self.layout_combo_seen = self.layoutIndex(self.profile().layout);
    }

    fn setStr(self: *Launcher, dst: *[]const u8, buf: []const u8) bool {
        const s = bufStr(buf);
        if (std.mem.eql(u8, dst.*, s)) return false;
        dst.* = self.arena.dupe(u8, s) catch return false;
        return true;
    }

    fn themeColorPtr(self: *Launcher, idx: usize) *[]const u8 {
        return switch (idx) {
            0 => &self.cfg.theme.bg,
            1 => &self.cfg.theme.panel,
            2 => &self.cfg.theme.border,
            3 => &self.cfg.theme.text,
            4 => &self.cfg.theme.muted,
            5 => &self.cfg.theme.accent,
            6 => &self.cfg.theme.good,
            else => &self.cfg.theme.bad,
        };
    }

    fn applyPreset(self: *Launcher, preset: ThemePreset) void {
        self.cfg.theme.bg = self.arena.dupe(u8, preset.bg) catch preset.bg;
        self.cfg.theme.panel = self.arena.dupe(u8, preset.panel) catch preset.panel;
        self.cfg.theme.border = self.arena.dupe(u8, preset.border) catch preset.border;
        self.cfg.theme.text = self.arena.dupe(u8, preset.text) catch preset.text;
        self.cfg.theme.muted = self.arena.dupe(u8, preset.muted) catch preset.muted;
        self.cfg.theme.accent = self.arena.dupe(u8, preset.accent) catch preset.accent;
        self.cfg.theme.good = self.arena.dupe(u8, preset.good) catch preset.good;
        self.cfg.theme.bad = self.arena.dupe(u8, preset.bad) catch preset.bad;
        const vals = [_][]const u8{ preset.bg, preset.panel, preset.border, preset.text, preset.muted, preset.accent, preset.good, preset.bad };
        for (0..8) |i| {
            if (self.active != theme_fields[i]) setBuf(&self.theme_col_bufs[i], vals[i]);
        }
        applyTheme(self.cfg.theme);
        self.dirty = true;
    }

    fn applyCurrentTheme(self: *Launcher) void {
        applyTheme(self.cfg.theme);
        if (self.active != .theme_font and !std.mem.eql(u8, self.applied_font, self.cfg.theme.font)) {
            ui_font.initWithFont(self.store, self.cfg.theme.font);
            self.applied_font = self.arena.dupe(u8, self.cfg.theme.font) catch self.applied_font;
        }
    }

    fn applyAspectFromWidth(self: *Launcher) void {
        if (self.cfg.profiles.len == 0) return;
        const d = &self.profile().display;
        if (d.aspect_w < 1 or d.aspect_h < 1) return;
        const nh = @divTrunc(@as(i64, d.width) * @as(i64, d.aspect_h), @as(i64, d.aspect_w));
        d.height = @intCast(std.math.clamp(nh, 64, 4320));
        self.height_f.synced = false;
    }

    fn applyAspectFromHeight(self: *Launcher) void {
        if (self.cfg.profiles.len == 0) return;
        const d = &self.profile().display;
        if (d.aspect_w < 1 or d.aspect_h < 1) return;
        const nw = @divTrunc(@as(i64, d.height) * @as(i64, d.aspect_w), @as(i64, d.aspect_h));
        d.width = @intCast(std.math.clamp(nw, 64, 7680));
        self.width_f.synced = false;
    }

    fn flushBuffers(self: *Launcher) void {
        if (self.cfg.profiles.len > 0) {
            const p = self.profile();
            if (self.setStr(&p.name, &self.name_buf)) self.dirty = true;
            if (self.setStr(&p.id, &self.id_buf)) self.dirty = true;
            if (self.setStr(&p.telemetry.host, &self.host_buf)) self.dirty = true;
            if (self.setStr(&p.font, &self.font_buf)) self.dirty = true;
            if (self.setStr(&p.game_exe, &self.exe_buf)) self.dirty = true;
        }
        if (self.active == .theme_font) {
            if (self.setStr(&self.cfg.theme.font, &self.theme_font_buf)) {
                self.dirty = true;
                self.theme_apply = true;
            }
        }
        for (0..8) |i| {
            if (self.active == theme_fields[i]) {
                if (self.setStr(self.themeColorPtr(i), &self.theme_col_bufs[i])) {
                    self.dirty = true;
                    self.theme_apply = true;
                }
            }
        }
    }

    fn saveConfig(self: *Launcher, show_msg: bool) bool {
        if (self.active == .layout) {
            if (self.cfg.profiles.len > 0) {
                const p = self.profile();
                if (self.setStr(&p.layout, &self.layout_buf)) self.dirty = true;
            }
        }
        self.flushBuffers();
        if (self.cfg.profiles.len > 0) {
            const p = self.profile();
            self.cfg.active = p.id;
        }
        config.validate(self.cfg) catch |err| {
            if (show_msg) self.setMsg(true, "{s}", .{config.validationMessage(err)});
            return false;
        };
        config.save(self.store, &self.cfg) catch |err| {
            if (show_msg) self.setMsg(true, "Save failed: {s}", .{@errorName(err)});
            return false;
        };
        self.dirty = false;
        if (show_msg) self.setMsg(false, "Saved data/config.json", .{});
        return true;
    }

    fn addProfile(self: *Launcher, duplicate: bool) void {
        const new_len = self.cfg.profiles.len + 1;
        const arr = self.arena.alloc(config.Profile, new_len) catch return;
        @memcpy(arr[0..self.cfg.profiles.len], self.cfg.profiles);
        var p: config.Profile = if (duplicate and self.cfg.profiles.len > 0)
            self.profile().*
        else
            config.Profile{
                .name = "New Profile",
                .game = .acr,
                .layout = "acr-rally",
                .units = .imperial,
                .display = .{},
                .telemetry = .{},
            };
        var id_buf: [64]u8 = undefined;
        const base_name = if (duplicate) p.name else "new-profile";
        const slug = config.slugify(&id_buf, base_name);
        var n: usize = 1;
        while (true) : (n += 1) {
            const cand = if (n == 1)
                std.fmt.allocPrint(self.arena, "{s}", .{slug}) catch return
            else
                std.fmt.allocPrint(self.arena, "{s}-{d}", .{ slug, n }) catch return;
            if (self.cfg.find(cand) == null) {
                p.id = cand;
                break;
            }
        }
        p.name = if (duplicate) std.fmt.allocPrint(self.arena, "{s} Copy", .{p.name}) catch p.name else p.name;
        arr[self.cfg.profiles.len] = p;
        self.cfg.profiles = arr;
        self.selected = new_len - 1;
        self.dirty = true;
        self.syncFromProfile();
        self.setMsg(false, "Added profile '{s}'", .{p.id});
    }

    fn deleteProfile(self: *Launcher) void {
        if (self.cfg.profiles.len <= 1) {
            self.setMsg(true, "At least one profile is required.", .{});
            return;
        }
        const arr = self.arena.alloc(config.Profile, self.cfg.profiles.len - 1) catch return;
        var j: usize = 0;
        for (self.cfg.profiles, 0..) |p, i| {
            if (i == self.selected) continue;
            arr[j] = p;
            j += 1;
        }
        self.cfg.profiles = arr;
        if (self.selected >= arr.len) self.selected = arr.len - 1;
        self.dirty = true;
        self.syncFromProfile();
        self.setMsg(false, "Deleted profile.", .{});
    }

    fn launchSelected(self: *Launcher) void {
        if (!self.saveConfig(true)) return;
        const p = self.profile();
        if (self.runningPid()) |pid| _ = terminateProcess(pid);

        const exe = guiExePath(self.io, self.gpa) catch |err| {
            self.setMsg(true, "Cannot find simdash.exe: {s}", .{@errorName(err)});
            return;
        };
        defer self.gpa.free(exe);
        const argv = [_][]const u8{ exe, "run", "--profile", p.id };
        spawnDetached(self.io, self.gpa, &argv) catch |err| {
            self.setMsg(true, "Launch failed: {s}", .{@errorName(err)});
            return;
        };
        self.setMsg(false, "Launching '{s}'...", .{p.name});
        self.status = null;
        self.status_timer = -10.0;
    }

    fn editSelected(self: *Launcher) void {
        if (!self.saveConfig(true)) return;
        const p = self.profile();
        const exe = guiExePath(self.io, self.gpa) catch |err| {
            self.setMsg(true, "Cannot find simdash.exe: {s}", .{@errorName(err)});
            return;
        };
        defer self.gpa.free(exe);
        const argv = [_][]const u8{ exe, "editor", "--layout", p.layout };
        spawnDetached(self.io, self.gpa, &argv) catch |err| {
            self.setMsg(true, "Editor launch failed: {s}", .{@errorName(err)});
            return;
        };
        self.setMsg(false, "Opened editor for '{s}'", .{p.layout});
    }

    fn openDataFolder(self: *Launcher) void {
        const argv = [_][]const u8{ "explorer.exe", self.store.data_dir };
        spawnDetached(self.io, self.gpa, &argv) catch {
            self.setMsg(true, "Could not open data folder.", .{});
        };
    }

    fn runningPid(self: *Launcher) ?u32 {
        if (self.status) |st| {
            if (st.pid != 0 and processAlive(st.pid)) return st.pid;
        }
        return null;
    }

    fn stopRunning(self: *Launcher) void {
        if (self.runningPid()) |pid| {
            _ = terminateProcess(pid);
            self.status = null;
            self.setMsg(false, "Stopped dashboard.", .{});
        } else {
            self.setMsg(false, "No dashboard is running.", .{});
        }
    }

    fn pollStatus(self: *Launcher) void {
        var a = std.heap.ArenaAllocator.init(self.gpa);
        defer a.deinit();
        const st = readStatus(self.store, a.allocator());
        if (st) |s| {
            if (s.pid != 0 and !processAlive(s.pid)) {
                self.status = null;
            } else {
                const bufs = &self.status_bufs;
                setBuf(&bufs[0], s.profile);
                setBuf(&bufs[1], s.layout);
                setBuf(&bufs[2], s.backend);
                self.status = .{
                    .pid = s.pid,
                    .profile = bufs[0][0..bufStr(&bufs[0]).len],
                    .layout = bufs[1][0..bufStr(&bufs[1]).len],
                    .backend = bufs[2][0..bufStr(&bufs[2]).len],
                    .connected = s.connected,
                    .race_on = s.race_on,
                    .stamp_ms = s.stamp_ms,
                    .started_ms = s.started_ms,
                };
            }
        } else {
            self.status = null;
        }
    }

    // -----------------------------------------------------------------------
    // Searchable dropdown
    // -----------------------------------------------------------------------

    fn monitorOptionCount(self: *Launcher) usize {
        _ = self;
        const mc = rl.getMonitorCount();
        const n: usize = if (mc > 0) @intCast(@min(mc, 8)) else 0;
        return 1 + n;
    }

    fn pickerCount(self: *Launcher) usize {
        return switch (self.pick.kind) {
            .none => 0,
            .game => config.Game.all().len,
            .units => 2,
            .layout => blk: {
                const extra: usize = if (self.cfg.profiles.len > 0 and !self.layoutInList(self.profile().layout)) 1 else 0;
                break :blk self.layouts.len + extra;
            },
            .monitor => self.monitorOptionCount(),
        };
    }

    fn pickerTitle(kind: PickKind) []const u8 {
        return switch (kind) {
            .none => "",
            .game => "Select game",
            .units => "Select units",
            .layout => "Select layout",
            .monitor => "Select monitor",
        };
    }

    fn optionFor(self: *Launcher, kind: PickKind, idx: usize, buf: []u8) []const u8 {
        switch (kind) {
            .none => return "",
            .game => {
                const all = config.Game.all();
                if (idx < all.len) return all[idx].name();
                return "";
            },
            .units => return if (idx == 0) "Metric" else "Imperial",
            .layout => {
                if (idx < self.layouts.len) return self.layouts[idx];
                if (self.cfg.profiles.len > 0) return self.profile().layout;
                return "";
            },
            .monitor => {
                if (idx == 0) return "Auto (lowest)";
                const mi: i32 = @intCast(idx - 1);
                return fmtZ(buf, "Monitor {d} ({d}x{d})", .{ mi + 1, rl.getMonitorWidth(mi), rl.getMonitorHeight(mi) });
            },
        }
    }

    fn pickerCurrent(self: *Launcher, kind: PickKind) usize {
        if (kind == .none or self.cfg.profiles.len == 0) return 0;
        const p = self.profile();
        return switch (kind) {
            .none => 0,
            .game => @intFromEnum(p.game),
            .units => @intFromEnum(p.units),
            .layout => blk: {
                const idx = self.layoutIndex(p.layout);
                if (idx >= 0) break :blk @intCast(idx);
                break :blk self.layouts.len;
            },
            .monitor => blk: {
                if (p.display.monitor < 0) break :blk 0;
                const idx: usize = @intCast(p.display.monitor + 1);
                break :blk @min(idx, self.monitorOptionCount() - 1);
            },
        };
    }

    fn filterPicker(self: *Launcher) void {
        const count = self.pickerCount();
        const q = self.pick.filter[0..self.pick.filter_len];
        var n: usize = 0;
        var idx: usize = 0;
        while (idx < count and n < self.pick.matches.len) : (idx += 1) {
            var obuf: [128]u8 = undefined;
            const label = self.optionFor(self.pick.kind, idx, &obuf);
            if (ciContains(label, q)) {
                self.pick.matches[n] = idx;
                n += 1;
            }
        }
        self.pick.match_count = n;
        if (self.pick.sel >= n) self.pick.sel = 0;
        self.pick.scroll = 0;
    }

    fn openPicker(self: *Launcher, kind: PickKind, anchor: rl.Rectangle) void {
        self.cp.close();
        self.active = .none;
        self.pick = .{
            .open = true,
            .kind = kind,
            .anchor = anchor,
            .fresh = true,
            .sel = 0,
            .scroll = 0,
            .match_count = 0,
        };
        self.pickerInputReset();
        self.filterPicker();
        const cur = self.pickerCurrent(kind);
        for (self.pick.matches[0..self.pick.match_count], 0..) |idx, i| {
            if (idx == cur) {
                self.pick.sel = i;
                break;
            }
        }
    }

    fn pickerInputReset(self: *Launcher) void {
        self.pick.filter = @splat(0);
        self.pick.filter_len = 0;
        self.pick.filter[0] = 0;
    }

    fn closePicker(self: *Launcher) void {
        self.pick.open = false;
        self.pick.kind = .none;
        self.pick.fresh = false;
    }

    fn pickerInput(self: *Launcher) void {
        var changed = false;
        var ch = rl.getCharPressed();
        while (ch > 0) : (ch = rl.getCharPressed()) {
            if (ch >= 32 and ch <= 126 and self.pick.filter_len + 1 < self.pick.filter.len) {
                self.pick.filter[self.pick.filter_len] = @intCast(ch);
                self.pick.filter_len += 1;
                self.pick.filter[self.pick.filter_len] = 0;
                changed = true;
            }
        }
        if (rl.isKeyPressed(.backspace) and self.pick.filter_len > 0) {
            self.pick.filter_len -= 1;
            self.pick.filter[self.pick.filter_len] = 0;
            changed = true;
        }
        if (changed) {
            self.filterPicker();
            self.pick.sel = 0;
            return;
        }
        const n = self.pick.match_count;
        if (n == 0) return;
        if (rl.isKeyPressed(.down)) {
            self.pick.sel = (self.pick.sel + 1) % n;
        } else if (rl.isKeyPressed(.up)) {
            self.pick.sel = if (self.pick.sel == 0) n - 1 else self.pick.sel - 1;
        } else if (rl.isKeyPressed(.enter) or rl.isKeyPressed(.kp_enter)) {
            if (self.pick.sel < n) self.pickerSelect(self.pick.matches[self.pick.sel]);
        }
    }

    fn pickerSelect(self: *Launcher, idx: usize) void {
        const kind = self.pick.kind;
        self.closePicker();
        self.active = .none;
        if (self.cfg.profiles.len == 0) return;
        const p = self.profile();
        switch (kind) {
            .none => {},
            .game => {
                const all = config.Game.all();
                if (idx < all.len and all[idx] != p.game) {
                    p.game = all[idx];
                    self.dirty = true;
                }
            },
            .units => {
                const nu: units.System = if (idx == 0) .metric else .imperial;
                if (nu != p.units) {
                    p.units = nu;
                    self.dirty = true;
                }
            },
            .layout => {
                var obuf: [128]u8 = undefined;
                const chosen = self.optionFor(.layout, idx, &obuf);
                if (chosen.len > 0 and !std.mem.eql(u8, chosen, p.layout)) {
                    p.layout = self.arena.dupe(u8, chosen) catch p.layout;
                    setBuf(&self.layout_buf, p.layout);
                    self.dirty = true;
                }
            },
            .monitor => {
                const m: i32 = if (idx == 0) -1 else @intCast(idx - 1);
                if (m != p.display.monitor) {
                    p.display.monitor = m;
                    self.dirty = true;
                }
            },
        }
    }

    fn drawPicker(self: *Launcher) void {
        const sw: f32 = @floatFromInt(rl.getScreenWidth());
        const sh: f32 = @floatFromInt(rl.getScreenHeight());
        const fresh = self.pick.fresh;
        self.pick.fresh = false;
        if (!fresh) self.pickerInput();
        if (!self.pick.open) return;

        const kind = self.pick.kind;
        const count = self.pick.match_count;
        const row_h: f32 = 36.0;
        const max_rows: usize = 8;
        const visible_rows: usize = @min(@max(count, 1), max_rows);
        const list_h: f32 = @as(f32, @floatFromInt(visible_rows)) * row_h;
        const pw: f32 = @max(self.pick.anchor.width, 360.0);
        const ph: f32 = 82.0 + list_h + 10.0;
        const px: f32 = std.math.clamp(self.pick.anchor.x, 8.0, @max(8.0, sw - pw - 8.0));
        var py: f32 = self.pick.anchor.y + self.pick.anchor.height + 4.0;
        if (py + ph > sh - 8.0) py = @max(8.0, self.pick.anchor.y - ph - 4.0);
        if (py < 8.0) py = 8.0;
        const panel = rect(px, py, pw, ph);
        const mouse = rl.getMousePosition();

        rl.drawRectangle(0, 0, @intFromFloat(sw), @intFromFloat(sh), rl.Color{ .r = 0, .g = 0, .b = 0, .a = 85 });
        rl.drawRectangleRec(panel, col_panel);
        rl.drawRectangleLinesEx(panel, 1.0, col_accent);
        ui_font.drawText(pickerTitle(kind), px + 12.0, py + 9.0, 15, col_muted);

        const search = rect(px + 10.0, py + 32.0, pw - 20.0, 38.0);
        rl.drawRectangleRec(search, mixHex(col_bg, col_panel, 0.5));
        rl.drawRectangleLinesEx(search, 1.0, col_accent);
        const q = self.pick.filter[0..self.pick.filter_len];
        if (q.len == 0) {
            ui_font.drawText("Type to search...", search.x + 9.0, search.y + 9.0, 17, col_muted);
        } else {
            ui_font.drawText(q, search.x + 9.0, search.y + 9.0, 17, col_text);
        }
        if (@mod(rl.getTime() * 2.0, 1.0) < 0.55) {
            const qw = ui_font.textWidth(q, 17);
            const cx = @min(search.x + search.width - 12.0, search.x + 9.0 + qw + 2.0);
            rl.drawRectangleRec(rect(cx, search.y + 7.0, 2.0, search.height - 14.0), col_accent);
        }

        const list = rect(px + 10.0, py + 78.0, pw - 20.0, list_h);
        rl.drawRectangleRec(list, col_bg);
        rl.drawRectangleLinesEx(list, 1.0, col_border);
        if (rl.checkCollisionPointRec(mouse, list)) {
            self.pick.scroll -= rl.getMouseWheelMove() * row_h * 2.0;
        }
        const total_h = @as(f32, @floatFromInt(count)) * row_h;
        const max_scroll = @max(0.0, total_h - list.height);
        self.pick.scroll = std.math.clamp(self.pick.scroll, 0.0, max_scroll);

        const cur = self.pickerCurrent(kind);
        var clicked: ?usize = null;
        rl.beginScissorMode(@intFromFloat(list.x), @intFromFloat(list.y), @intFromFloat(list.width), @intFromFloat(list.height));
        if (count == 0) {
            ui_font.drawText("No matching options", list.x + 12.0, list.y + 8.0, 17, col_muted);
        }
        var row: usize = 0;
        while (row < count) : (row += 1) {
            const ry = list.y + @as(f32, @floatFromInt(row)) * row_h - self.pick.scroll;
            if (ry + row_h <= list.y or ry >= list.y + list.height) continue;
            const rr = rect(list.x + 3.0, ry + 2.0, list.width - 6.0, row_h - 4.0);
            const hover = rl.checkCollisionPointRec(mouse, rr) and rl.checkCollisionPointRec(mouse, list);
            const is_sel = row == self.pick.sel;
            const is_cur = self.pick.matches[row] == cur;
            if (is_sel) {
                rl.drawRectangleRec(rr, mixHex(col_panel, col_accent, 0.20));
                rl.drawRectangleLinesEx(rr, 1.0, col_accent);
            } else if (hover) {
                rl.drawRectangleRec(rr, mixHex(col_panel, col_text, 0.07));
            }
            var obuf: [128]u8 = undefined;
            const label = self.optionFor(kind, self.pick.matches[row], &obuf);
            drawFit(label, rr.x + 10.0, rr.y + 7.0, 17, rr.width - 42.0, if (is_sel) col_text else if (is_cur) col_accent else col_text);
            if (is_cur) {
                const tw = @min(ui_font.textWidth(label, 17), rr.width - 42.0);
                _ = tw;
                rl.drawCircle(@intFromFloat(rr.x + rr.width - 17.0), @intFromFloat(rr.y + rr.height * 0.5), 4.0, col_accent);
            }
            if (!fresh and hover and rl.isMouseButtonPressed(.left)) clicked = row;
        }
        rl.endScissorMode();

        if (max_scroll > 0.0) {
            const track = rect(list.x + list.width - 7.0, list.y + 3.0, 4.0, list.height - 6.0);
            rl.drawRectangleRec(track, mixHex(col_border, col_bg, 0.5));
            const thumb_h = @max(18.0, track.height * (list.height / total_h));
            const thumb_y = track.y + (track.height - thumb_h) * (self.pick.scroll / max_scroll);
            rl.drawRectangleRec(rect(track.x, thumb_y, track.width, thumb_h), col_accent);
        }

        if (clicked) |ci| {
            if (ci < count) {
                self.pickerSelect(self.pick.matches[ci]);
                return;
            }
        }
        if (!fresh and rl.isMouseButtonPressed(.left) and !rl.checkCollisionPointRec(mouse, panel)) {
            self.closePicker();
        }
    }

    fn dropdownButton(self: *Launcher, bounds: rl.Rectangle, text: []const u8, active: bool) bool {
        _ = self;
        const mouse = rl.getMousePosition();
        const hover = rl.checkCollisionPointRec(mouse, bounds);
        const locked = gui.isLocked();
        const bg = if (active)
            mixHex(col_panel, col_accent, 0.16)
        else if (hover and !locked)
            mixHex(col_bg, col_panel, 0.85)
        else
            mixHex(col_bg, col_panel, 0.55);
        rl.drawRectangleRec(bounds, bg);
        rl.drawRectangleLinesEx(bounds, 1.0, if (active) col_accent else mixHex(col_border, col_text, 0.12));
        const ty = bounds.y + (bounds.height - 20.0) * 0.5 - 1.0;
        drawFit(text, bounds.x + 10.0, ty, 18, bounds.width - 42.0, col_text);
        const ax = bounds.x + bounds.width - 19.0;
        const ay = bounds.y + bounds.height * 0.5;
        rl.drawTriangle(.{ .x = ax - 5.0, .y = ay - 3.0 }, .{ .x = ax + 5.0, .y = ay - 3.0 }, .{ .x = ax, .y = ay + 4.0 }, if (active) col_accent else col_muted);
        return !locked and hover and rl.isMouseButtonPressed(.left);
    }

    // -----------------------------------------------------------------------
    // Colour picker popup (theme colours)
    // -----------------------------------------------------------------------

    fn openColorPopup(self: *Launcher, idx: usize, anchor: rl.Rectangle) void {
        self.closePicker();
        self.active = .none;
        ui_input.sel_all = false;
        self.color_idx = idx;
        self.cp.openAt(anchor, colorOr(self.themeColorPtr(idx).*, col_accent));
    }

    fn drawColorPopup(self: *Launcher) void {
        const idx = self.color_idx;
        if (idx >= 8) {
            self.cp.close();
            return;
        }
        const target = self.themeColorPtr(idx);
        var title_buf: [64]u8 = undefined;
        const title = fmtZ(&title_buf, "COLOR  ·  {s}", .{theme_labels[idx]});
        if (color_picker.drawPopup(&self.cp, title, colorOr(target.*, col_accent), col_panel, col_border, col_text, col_muted, col_accent)) |c| {
            var hbuf: [16]u8 = undefined;
            const hex = render.formatColor(&hbuf, c);
            setBuf(&self.color_hex_bufs[idx], hex);
            target.* = bufStr(&self.color_hex_bufs[idx]);
            setBuf(&self.theme_col_bufs[idx], hex);
            self.dirty = true;
            applyTheme(self.cfg.theme);
        }
    }

    // -----------------------------------------------------------------------
    // Tab content
    // -----------------------------------------------------------------------

    fn section(self: *Launcher, x: f32, y: f32, w: f32, title: []const u8) void {
        _ = self;
        ui_font.drawText(title, x, y, 18, col_accent);
        rl.drawRectangleRec(rect(x, y + 27.0, w, 1.0), col_border);
    }

    fn drawTabButton(self: *Launcher, bounds: rl.Rectangle, title: []const u8, active: bool) bool {
        _ = self;
        const locked = gui.isLocked();
        const hover = !locked and rl.checkCollisionPointRec(rl.getMousePosition(), bounds);
        const bg = if (active)
            mixHex(col_panel, col_accent, 0.18)
        else if (hover)
            mixHex(col_panel, col_text, 0.06)
        else
            col_panel;
        rl.drawRectangleRec(bounds, bg);
        rl.drawRectangleRec(rect(bounds.x, bounds.y, bounds.width, 1.0), col_border);
        rl.drawRectangleRec(rect(bounds.x, bounds.y + bounds.height - 1.0, bounds.width, 1.0), if (active) col_accent else col_border);
        if (active) rl.drawRectangleRec(rect(bounds.x, bounds.y + bounds.height - 3.0, bounds.width, 2.0), col_accent);
        const tw = ui_font.textWidth(title, 18);
        ui_font.drawText(title, bounds.x + (bounds.width - tw) * 0.5, bounds.y + (bounds.height - 20.0) * 0.5 - 1.0, 18, if (active) col_accent else col_muted);
        return hover and rl.isMouseButtonPressed(.left);
    }

    fn drawProfileTab(self: *Launcher, rx: f32, rw: f32, ct: f32) void {
        if (self.cfg.profiles.len == 0) return;
        const p = self.profile();
        const left_w: f32 = 340.0;
        const c2x = rx + 420.0;
        const c2w = rw - 420.0;
        const fh: f32 = 34.0;
        var y = ct;

        // Row 1: name + id.
        labelText("Name", rx, y, fh, col_muted);
        _ = textField(&self.active, .name, rect(rx + 88.0, y, left_w - 88.0, fh), &self.name_buf);
        labelText("ID", c2x, y, fh, col_muted);
        _ = textField(&self.active, .id, rect(c2x + 44.0, y, c2w - 44.0, fh), &self.id_buf);
        y += 44.0;

        // Row 2: game + units (searchable dropdowns).
        labelText("Game", rx, y, fh, col_muted);
        {
            const gb = rect(rx + 88.0, y, left_w - 88.0, fh);
            if (self.dropdownButton(gb, p.game.name(), self.pick.open and self.pick.kind == .game)) self.openPicker(.game, gb);
        }
        labelText("Units", c2x, y, fh, col_muted);
        {
            const ub = rect(c2x + 64.0, y, 200.0, fh);
            if (self.dropdownButton(ub, if (p.units == .metric) "Metric" else "Imperial", self.pick.open and self.pick.kind == .units)) self.openPicker(.units, ub);
        }
        y += 44.0;

        // Row 3: layout dropdown + refresh.
        labelText("Layout", rx, y, fh, col_muted);
        {
            const lb = rect(rx + 88.0, y, rw - 88.0 - 100.0, fh);
            if (self.dropdownButton(lb, p.layout, self.pick.open and self.pick.kind == .layout)) self.openPicker(.layout, lb);
            if (buttonZ(rect(rx + rw - 92.0, y, 92.0, fh), "Refresh")) {
                self.refreshLayouts();
                self.setMsg(false, "Layout list refreshed.", .{});
            }
        }
        y += 44.0;

        // Row 4: HUD font.
        labelText("HUD font", rx, y, fh, col_muted);
        _ = textField(&self.active, .font, rect(rx + 88.0, y, rw - 88.0, fh), &self.font_buf);
        y += 46.0;

        // Telemetry section.
        self.section(rx, y, rw, "TELEMETRY");
        y += 36.0;
        labelText("Host", rx, y, fh, col_muted);
        _ = textField(&self.active, .host, rect(rx + 88.0, y, left_w - 88.0, fh), &self.host_buf);
        labelText("Port", c2x, y, fh, col_muted);
        if (intField(&self.active, .port, rect(c2x + 64.0, y, 110.0, fh), &self.port_f, @as(i32, p.telemetry.port), 0, 65535)) |np| {
            const u: u16 = @intCast(np);
            if (u != p.telemetry.port) {
                p.telemetry.port = u;
                self.dirty = true;
            }
        }
        var only_racing = p.telemetry.only_racing;
        if (checkBoxZ(rect(c2x + 196.0, y + 5.0, 24.0, 24.0), "Only while racing", &only_racing)) {
            p.telemetry.only_racing = only_racing;
            self.dirty = true;
        }
        y += 44.0;

        // Display section.
        self.section(rx, y, rw, "DISPLAY");
        y += 36.0;
        labelText("Monitor", rx, y, fh, col_muted);
        {
            const mb = rect(rx + 88.0, y, left_w - 88.0, fh);
            var mtext_buf: [80]u8 = undefined;
            const mtext = if (p.display.monitor < 0)
                "Auto (lowest)"
            else
                fmtZ(&mtext_buf, "Monitor {d} ({d}x{d})", .{ p.display.monitor + 1, rl.getMonitorWidth(p.display.monitor), rl.getMonitorHeight(p.display.monitor) });
            if (self.dropdownButton(mb, mtext, self.pick.open and self.pick.kind == .monitor)) self.openPicker(.monitor, mb);
        }
        labelText("FPS", c2x, y, fh, col_muted);
        if (intField(&self.active, .fps, rect(c2x + 52.0, y, 96.0, fh), &self.fps_f, p.display.fps, 0, 480)) |nf| {
            if (nf != p.display.fps) {
                p.display.fps = nf;
                self.dirty = true;
            }
        }
        y += 44.0;

        // Row: size + aspect lock.
        labelText("Width", rx, y, fh, col_muted);
        if (intField(&self.active, .width, rect(rx + 76.0, y, 112.0, fh), &self.width_f, p.display.width, 64, 7680)) |nv| {
            if (nv != p.display.width) {
                p.display.width = nv;
                self.dirty = true;
                if (p.display.lock_aspect) self.applyAspectFromWidth();
            }
        }
        labelText("Height", rx + 202.0, y, fh, col_muted);
        if (intField(&self.active, .height, rect(rx + 276.0, y, 112.0, fh), &self.height_f, p.display.height, 64, 4320)) |nv| {
            if (nv != p.display.height) {
                p.display.height = nv;
                self.dirty = true;
                if (p.display.lock_aspect) self.applyAspectFromHeight();
            }
        }
        var lock = p.display.lock_aspect;
        if (checkBoxZ(rect(c2x, y + 5.0, 24.0, 24.0), "Lock aspect", &lock)) {
            p.display.lock_aspect = lock;
            self.dirty = true;
            if (lock) self.applyAspectFromWidth();
        }
        labelText("W", c2x + 150.0, y, fh, col_muted);
        if (intField(&self.active, .aspect_w, rect(c2x + 170.0, y, 64.0, fh), &self.aspect_w_f, p.display.aspect_w, 1, 100)) |nw| {
            if (nw != p.display.aspect_w) {
                p.display.aspect_w = nw;
                self.dirty = true;
                if (p.display.lock_aspect) self.applyAspectFromWidth();
            }
        }
        labelText(":", c2x + 238.0, y, fh, col_muted);
        labelText("H", c2x + 252.0, y, fh, col_muted);
        if (intField(&self.active, .aspect_h, rect(c2x + 272.0, y, 64.0, fh), &self.aspect_h_f, p.display.aspect_h, 1, 100)) |nh| {
            if (nh != p.display.aspect_h) {
                p.display.aspect_h = nh;
                self.dirty = true;
                if (p.display.lock_aspect) self.applyAspectFromWidth();
            }
        }
        // Quick aspect presets.
        const presets = [_][2]i32{ .{ 16, 9 }, .{ 4, 3 }, .{ 21, 9 }, .{ 1, 1 } };
        const preset_labels = [_][]const u8{ "16:9", "4:3", "21:9", "1:1" };
        for (presets, 0..) |ratio, i| {
            const rb = rect(c2x + 348.0 + @as(f32, @floatFromInt(i)) * 58.0, y, 54.0, fh);
            if (buttonZ(rb, preset_labels[i])) {
                if (p.display.aspect_w != ratio[0] or p.display.aspect_h != ratio[1]) {
                    p.display.aspect_w = ratio[0];
                    p.display.aspect_h = ratio[1];
                    self.aspect_w_f.synced = false;
                    self.aspect_h_f.synced = false;
                    self.dirty = true;
                    if (p.display.lock_aspect) self.applyAspectFromWidth();
                }
            }
        }
        y += 44.0;

        // Row: custom position.
        var has_pos = p.display.x != null and p.display.y != null;
        if (checkBoxZ(rect(rx, y + 5.0, 24.0, 24.0), "Custom position", &has_pos)) {
            if (has_pos) {
                p.display.x = 0;
                p.display.y = 0;
                self.posx_f.synced = false;
                self.posy_f.synced = false;
            } else {
                p.display.x = null;
                p.display.y = null;
            }
            self.dirty = true;
        }
        labelText("X", c2x, y, fh, col_muted);
        labelText("Y", c2x + 170.0, y, fh, col_muted);
        if (has_pos) {
            if (intField(&self.active, .pos_x, rect(c2x + 30.0, y, 120.0, fh), &self.posx_f, p.display.x orelse 0, -10000, 10000)) |nx| {
                if (p.display.x == null or p.display.x.? != nx) {
                    p.display.x = nx;
                    self.dirty = true;
                }
            }
            if (intField(&self.active, .pos_y, rect(c2x + 200.0, y, 120.0, fh), &self.posy_f, p.display.y orelse 0, -10000, 10000)) |ny| {
                if (p.display.y == null or p.display.y.? != ny) {
                    p.display.y = ny;
                    self.dirty = true;
                }
            }
        } else {
            drawStaticBox(rect(c2x + 30.0, y, 120.0, fh), "0");
            drawStaticBox(rect(c2x + 200.0, y, 120.0, fh), "0");
        }
        y += 44.0;

        // Row: window flags.
        var borderless = p.display.borderless;
        if (checkBoxZ(rect(rx, y + 5.0, 24.0, 24.0), "Borderless", &borderless)) {
            p.display.borderless = borderless;
            self.dirty = true;
        }
        var topmost = p.display.always_on_top;
        if (checkBoxZ(rect(rx + 200.0, y + 5.0, 24.0, 24.0), "Always on top", &topmost)) {
            p.display.always_on_top = topmost;
            self.dirty = true;
        }
        var hide_cur = p.display.hide_cursor;
        if (checkBoxZ(rect(rx + 430.0, y + 5.0, 24.0, 24.0), "Hide cursor", &hide_cur)) {
            p.display.hide_cursor = hide_cur;
            self.dirty = true;
        }
        y += 46.0;

        // Advanced section.
        self.section(rx, y, rw, "ADVANCED");
        y += 36.0;
        labelText("Game exe", rx, y, fh, col_muted);
        _ = textField(&self.active, .game_exe, rect(rx + 100.0, y, rw - 100.0, fh), &self.exe_buf);
        y += 44.0;

        var info_buf: [512]u8 = undefined;
        const info = fmtZ(&info_buf, "Layout file: data/layouts/{s}.sdash.json   ·   Window {d}x{d}{s}", .{
            p.layout,
            p.display.width,
            p.display.height,
            if (p.display.lock_aspect) " (aspect locked)" else "",
        });
        drawFit(info, rx, y, 15, rw, col_muted);
    }

    fn themeColorRow(self: *Launcher, idx: usize, x: f32, y: f32, w: f32, fh: f32) void {
        const lw: f32 = 114.0;
        labelText(theme_labels[idx], x, y, fh, col_muted);
        const sw_w: f32 = 48.0;
        const sw = rect(x + lw, y + 3.0, sw_w, fh - 6.0);
        const c = colorOr(self.themeColorPtr(idx).*, col_accent);
        color_picker.drawCheckerboard(sw, 6.0);
        rl.drawRectangleRec(sw, c);
        rl.drawRectangleLinesEx(sw, 1.0, col_border);
        const mouse = rl.getMousePosition();
        const hover = rl.checkCollisionPointRec(mouse, sw);
        if (hover and !gui.isLocked()) rl.drawRectangleLinesEx(sw, 2.0, col_accent);
        if (!gui.isLocked() and !self.cp.open and hover and rl.isMouseButtonPressed(.left)) {
            self.openColorPopup(idx, sw);
        }
        const field_x = x + lw + sw_w + 10.0;
        _ = textField(&self.active, theme_fields[idx], rect(field_x, y, w - lw - sw_w - 10.0, fh), &self.theme_col_bufs[idx]);
    }

    fn drawThemeTab(self: *Launcher, rx: f32, rw: f32, ct: f32) void {
        const fh: f32 = 34.0;

        // Presets.
        self.section(rx, ct, rw, "THEME PRESETS");
        var px = rx;
        for (theme_presets) |preset| {
            if (buttonZ(rect(px, ct + 38.0, 140.0, fh), preset.name)) {
                self.applyPreset(preset);
            }
            px += 148.0;
        }

        // Colour rows in two columns.
        const colors_y = ct + 92.0;
        self.section(rx, colors_y, rw, "COLORS");
        const col_w = (rw - 24.0) * 0.5;
        const row_step: f32 = 46.0;
        var i: usize = 0;
        while (i < 8) : (i += 1) {
            const cx = rx + if (i < 4) @as(f32, 0.0) else col_w + 24.0;
            const ry = colors_y + 40.0 + @as(f32, @floatFromInt(i % 4)) * row_step;
            self.themeColorRow(i, cx, ry, col_w, fh);
        }

        // UI font.
        const font_y = colors_y + 40.0 + 4.0 * row_step + 14.0;
        self.section(rx, font_y, rw, "UI FONT");
        const fy = font_y + 38.0;
        labelText("Font path", rx, fy, fh, col_muted);
        _ = textField(&self.active, .theme_font, rect(rx + 100.0, fy, rw - 100.0, fh), &self.theme_font_buf);
        ui_font.drawText("Path to a .ttf file (absolute or relative to data/). Leave empty for the built-in UI font.", rx, fy + 44.0, 16, col_muted);
        ui_font.drawText("Theme changes apply live. Press Save to store them in data/config.json.", rx, fy + 70.0, 16, col_muted);
    }

    fn draw(self: *Launcher, tick_ms: u32) void {
        _ = tick_ms;
        const sw: f32 = @floatFromInt(rl.getScreenWidth());
        const sh: f32 = @floatFromInt(rl.getScreenHeight());
        const now = rl.getTime();
        if (now - self.status_timer >= 0.5) {
            self.status_timer = now;
            self.pollStatus();
        }

        if (rl.isKeyPressed(.escape)) {
            if (self.pick.open) {
                self.closePicker();
            } else if (self.cp.open) {
                self.cp.close();
            } else {
                self.want_quit = true;
            }
        }
        self.syncThemeBuffers();

        const locked = self.pick.open or self.cp.open;
        if (locked) gui.lock();

        rl.beginDrawing();
        rl.clearBackground(col_bg);

        // Header.
        const title_w = textWidth("simdash", 40);
        drawText("simdash", 22, 14, 40, col_text);
        drawText("universal sim-racing dashboard launcher", 22 + title_w + 18, 28, 18, col_muted);

        var head_buf: [256]u8 = undefined;
        if (self.status) |st| {
            const live = if (st.connected) (if (st.race_on orelse false) "live" else "waiting for race") else "no telemetry";
            const msg = fmtZ(&head_buf, "RUNNING  {s}  [{s}]  {s}", .{ st.profile, st.backend, live });
            const mw = textWidth(msg, 18);
            const mx = sw - 22.0 - @as(f32, @floatFromInt(mw));
            drawText(msg, @intFromFloat(mx), 26, 18, col_good);
            rl.drawCircle(@intFromFloat(mx - 14.0), 36.0, 6.0, col_good);
        } else {
            const msg = "No dashboard running";
            const mw = textWidth(msg, 18);
            const mx = sw - 22.0 - @as(f32, @floatFromInt(mw));
            drawText(msg, @intFromFloat(mx), 26, 18, col_muted);
            rl.drawCircle(@intFromFloat(mx - 14.0), 36.0, 6.0, col_muted);
        }
        drawPanel(0, 66, sw, 2, col_border);

        // ---------------- Left panel: profiles ----------------
        const lp = rect(16, 78, 330, sh - 94);
        drawPanel(lp.x, lp.y, lp.width, lp.height, col_panel);
        rl.drawRectangleLinesEx(lp, 1, col_border);
        drawText("PROFILES", @intFromFloat(lp.x + 14), @intFromFloat(lp.y + 12), 18, col_accent);

        const list_top = lp.y + 44;
        const list_h = lp.height - 44 - 56;
        const list_rect = rect(lp.x + 8, list_top, lp.width - 16, list_h);
        const mouse = rl.getMousePosition();

        if (mouse.x >= list_rect.x and mouse.x <= list_rect.x + list_rect.width and
            mouse.y >= list_rect.y and mouse.y <= list_rect.y + list_rect.height)
        {
            self.list_scroll -= @as(i32, @intFromFloat(rl.getMouseWheelMove() * 44));
        }

        const entry_h: f32 = 64;
        const entry_step: i32 = 68;
        const total_h: i32 = @as(i32, @intCast(self.cfg.profiles.len)) * entry_step;
        const max_scroll: i32 = @max(0, total_h - @as(i32, @intFromFloat(list_h)));
        self.list_scroll = std.math.clamp(self.list_scroll, 0, max_scroll);

        rl.beginScissorMode(@intFromFloat(list_rect.x), @intFromFloat(list_rect.y), @intFromFloat(list_rect.width), @intFromFloat(list_rect.height));
        for (self.cfg.profiles, 0..) |p, i| {
            const ey = list_rect.y + @as(f32, @floatFromInt(i * entry_step)) - @as(f32, @floatFromInt(self.list_scroll));
            if (ey + entry_h < list_rect.y or ey > list_rect.y + list_rect.height) continue;
            const er = rect(list_rect.x, ey, list_rect.width, entry_h);
            const hover = rl.checkCollisionPointRec(mouse, er);
            const sel = i == self.selected;
            const running = if (self.status) |st| std.mem.eql(u8, st.profile, p.id) else false;
            const bg = if (sel)
                mixHex(col_panel, col_accent, 0.14)
            else if (hover)
                mixHex(col_panel, col_text, 0.05)
            else
                col_panel;
            rl.drawRectangleRec(er, bg);
            if (sel) rl.drawRectangleLinesEx(er, 1, col_accent);

            // Game badge.
            const badge = rect(er.x + 8, er.y + 11, 58, 42);
            drawPanel(badge.x, badge.y, badge.width, badge.height, col_bg);
            rl.drawRectangleLinesEx(badge, 1, col_border);
            const gw = textWidth(p.game.short(), 15);
            drawText(p.game.short(), @intFromFloat(badge.x + (badge.width - @as(f32, @floatFromInt(gw))) * 0.5), @intFromFloat(badge.y + 12), 15, col_accent);

            drawFit(p.name, er.x + 76, er.y + 9, 19, er.width - 76 - 26, col_text);
            var sub_buf: [200]u8 = undefined;
            const sub = fmtZ(&sub_buf, "{s}  ·  {s}", .{ p.id, p.layout });
            drawFit(sub, er.x + 76, er.y + 35, 14, er.width - 76 - 16, col_muted);
            if (running) {
                rl.drawCircle(@intFromFloat(er.x + er.width - 16), @intFromFloat(er.y + 20), 5, col_good);
            }
            if (!gui.isLocked() and hover and rl.isMouseButtonPressed(.left)) {
                if (self.selected != i) {
                    _ = self.saveConfig(false);
                    self.selected = i;
                    self.syncFromProfile();
                }
            }
        }
        rl.endScissorMode();

        // List buttons.
        const by = lp.y + lp.height - 46;
        const bw = (lp.width - 24) / 3;
        if (buttonZ(rect(lp.x + 8, by, bw - 2, 36), "+ Add")) self.addProfile(false);
        if (buttonZ(rect(lp.x + 8 + bw, by, bw - 2, 36), "Duplicate")) self.addProfile(true);
        if (buttonZ(rect(lp.x + 8 + bw * 2, by, bw, 36), "Delete")) self.deleteProfile();

        // ---------------- Right panel ----------------
        const rp = rect(360, 78, sw - 376, sh - 94);
        drawPanel(rp.x, rp.y, rp.width, rp.height, col_panel);
        rl.drawRectangleLinesEx(rp, 1, col_border);
        if (self.cfg.profiles.len == 0) {
            if (locked) gui.unlock();
            rl.endDrawing();
            return;
        }
        const rx = rp.x + 20;
        const rw = rp.width - 40;

        // Tabs.
        const tab_b = rect(rp.x + 12, rp.y + 12, 136, 36);
        if (self.drawTabButton(tab_b, "Profile", self.tab == 0) and self.tab != 0) {
            self.tab = 0;
            self.active = .none;
            ui_input.sel_all = false;
        }
        const tab_t = rect(rp.x + 148, rp.y + 12, 136, 36);
        if (self.drawTabButton(tab_t, "Theme", self.tab == 1) and self.tab != 1) {
            self.tab = 1;
            self.active = .none;
            ui_input.sel_all = false;
        }
        {
            const hint = "Changes apply live · Save writes data/config.json";
            const hw = textWidth(hint, 15);
            drawText(hint, @intFromFloat(rp.x + rp.width - 14.0 - @as(f32, @floatFromInt(hw))), @intFromFloat(rp.y + 22), 15, col_muted);
        }
        rl.drawRectangleRec(rect(rp.x + 12, rp.y + 48, rp.width - 24, 1), col_border);

        const ct = rp.y + 64;
        if (self.tab == 0) self.drawProfileTab(rx, rw, ct) else self.drawThemeTab(rx, rw, ct);

        self.flushBuffers();
        if (self.theme_apply) {
            self.theme_apply = false;
            applyTheme(self.cfg.theme);
        }
        if (self.active != .theme_font and !std.mem.eql(u8, self.applied_font, self.cfg.theme.font)) {
            ui_font.initWithFont(self.store, self.cfg.theme.font);
            self.applied_font = self.arena.dupe(u8, self.cfg.theme.font) catch self.applied_font;
        }

        // ---------------- Bottom action bar ----------------
        const bar_y = rp.y + rp.height - 54;
        drawPanel(rx, bar_y - 12, rw, 1, col_border);
        const running = self.runningPid() != null;
        const launch_label = if (running) "Stop Dashboard" else "Launch Dashboard";
        if (buttonZ(rect(rx, bar_y, 200, 38), launch_label)) {
            if (running) self.stopRunning() else self.launchSelected();
        }
        if (buttonZ(rect(rx + 208, bar_y, 140, 38), "Edit Layout")) self.editSelected();
        if (buttonZ(rect(rx + 356, bar_y, 100, 38), "Save")) {
            _ = self.saveConfig(true);
        }
        if (buttonZ(rect(rx + 464, bar_y, 100, 38), "Reload")) {
            self.cfg = loadConfigSafe(self.store, self.arena);
            if (self.cfg.findIndex(self.cfg.active)) |idx| self.selected = idx else self.selected = 0;
            if (self.selected >= self.cfg.profiles.len) self.selected = 0;
            self.dirty = false;
            self.syncFromProfile();
            self.syncThemeBuffers();
            self.theme_apply = true;
            self.setMsg(false, "Config reloaded.", .{});
        }
        if (buttonZ(rect(rx + 572, bar_y, 120, 38), "Open Data")) self.openDataFolder();

        const status_x = rx + 704.0;
        const status_w = @max(20.0, rx + rw - status_x);
        const status_y = bar_y + (38.0 - 20.0) * 0.5 - 1.0;
        if (self.msg_buf[0] != 0) {
            drawFit(bufStr(&self.msg_buf), status_x, status_y, 17, status_w, if (self.msg_error) col_bad else col_good);
        } else if (self.dirty) {
            drawFit("Unsaved changes", status_x, status_y, 17, status_w, col_accent);
        } else {
            drawFit("Ready", status_x, status_y, 17, status_w, col_muted);
        }

        if (locked) gui.unlock();
        if (self.pick.open) self.drawPicker();
        if (self.cp.open) self.drawColorPopup();
        rl.endDrawing();
    }
};

fn modeLauncher(init: std.process.Init) !void {
    const io = init.io;
    var store = Store.init(io, init.gpa) catch |err| fail(io, "cannot prepare data dir: {s}", .{@errorName(err)});
    defer store.deinit();
    builtins.ensureFiles(init.arena.allocator(), &store) catch {};

    rl.setConfigFlags(.{ .window_resizable = false, .vsync_hint = true });
    rl.initWindow(1440, 920, "simdash launcher");
    defer rl.closeWindow();
    rl.setExitKey(.null);
    rl.setTargetFPS(60);
    ui_font.init(&store);
    defer ui_font.deinit();

    var launcher = Launcher.create(init, &store) catch |err| fail(io, "launcher init failed: {s}", .{@errorName(err)});
    launcher.applyCurrentTheme();
    while (!rl.windowShouldClose() and !launcher.want_quit) {
        const now = rl.getTime();
        const tick_ms: u32 = @truncate(@as(u64, @intFromFloat(@min(@max(now, 0.0) * 1000.0, 4_000_000_000.0))));
        launcher.draw(tick_ms);
    }
    if (launcher.dirty) _ = launcher.saveConfig(false);
}


// ===========================================================================
// Editor (see editor section below)
// ===========================================================================

fn modeEditor(init: std.process.Init, layout_arg: ?[]const u8) !void {
    return editor.modeEditor(init, layout_arg);
}

// ===========================================================================
// Entry point
// ===========================================================================

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    const io = init.io;

    if (args.len <= 1) {
        return modeLauncher(init);
    }

    const mode = args[1];
    if (std.mem.eql(u8, mode, "--help") or std.mem.eql(u8, mode, "-h") or std.mem.eql(u8, mode, "help")) {
        printOut(io,
            \\simdash — universal sim-racing dashboard
            \\
            \\Usage:
            \\  simdash                          Open the launcher
            \\  simdash run --profile <id>       Run a dashboard
            \\  simdash editor [--layout <id|path>]
            \\                                   Open the layout editor
            \\  simdash probe --profile <id>     Print telemetry to stdout
            \\  simdash --version
            \\
            \\Profiles and layouts live in `data/` next to the executable.
            \\
        );
        return;
    }
    if (std.mem.eql(u8, mode, "--version") or std.mem.eql(u8, mode, "version")) {
        var vbuf: [128]u8 = undefined;
        printOut(io, std.fmt.bufPrint(&vbuf, "simdash {s}\n", .{tel.version}) catch "");
        return;
    }

    var profile_id: ?[]const u8 = null;
    var layout_arg: ?[]const u8 = null;
    var i: usize = 2;
    while (i < args.len) : (i += 1) {
        const a = args[i];
        if (std.mem.eql(u8, a, "--profile") or std.mem.eql(u8, a, "-p")) {
            if (i + 1 < args.len) {
                i += 1;
                profile_id = args[i];
            }
        } else if (std.mem.eql(u8, a, "--layout") or std.mem.eql(u8, a, "-l")) {
            if (i + 1 < args.len) {
                i += 1;
                layout_arg = args[i];
            }
        }
    }

    if (std.mem.eql(u8, mode, "run")) {
        if (profile_id) |id| return modeRun(init, id);
        // Default to the active profile if none given.
        var store = Store.init(io, init.gpa) catch |err| fail(io, "cannot prepare data dir: {s}", .{@errorName(err)});
        defer store.deinit();
        const cfg = loadConfigSafe(&store, arena);
        if (cfg.active.len > 0) return modeRun(init, cfg.active);
        if (cfg.profiles.len > 0) return modeRun(init, cfg.profiles[0].id);
        fail(io, "no profile specified and no profiles configured", .{});
    }
    if (std.mem.eql(u8, mode, "probe")) {
        if (profile_id) |id| return modeProbe(init, id);
        var store = Store.init(io, init.gpa) catch |err| fail(io, "cannot prepare data dir: {s}", .{@errorName(err)});
        defer store.deinit();
        const cfg = loadConfigSafe(&store, arena);
        if (cfg.active.len > 0) return modeProbe(init, cfg.active);
        if (cfg.profiles.len > 0) return modeProbe(init, cfg.profiles[0].id);
        fail(io, "no profile specified and no profiles configured", .{});
    }
    if (std.mem.eql(u8, mode, "editor")) {
        return modeEditor(init, layout_arg);
    }
    if (std.mem.eql(u8, mode, "launcher")) {
        return modeLauncher(init);
    }
    fail(io, "unknown mode '{s}' (try --help)", .{mode});
}
