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
// Dark raygui style
// ---------------------------------------------------------------------------

fn hexColor(v: u32) i32 {
    return @bitCast(v);
}

fn applyDarkStyle() void {
    @setEvalBranchQuota(200000);
    gui.setStyle(.default, .background_color, hexColor(0x0f131aff));
    gui.setStyle(.default, .line_color, hexColor(0x28303eff));
    gui.setStyle(.default, .text_size, 16);
    gui.setStyle(.default, .text_spacing, 1);

    inline for (.{ .button, .toggle, .checkbox, .combobox, .dropdownbox, .textbox, .valuebox, .slider, .listview, .progressbar, .statusbar }) |c| {
        gui.setStyle(c, .border_color_normal, hexColor(0x303a4dff));
        gui.setStyle(c, .base_color_normal, hexColor(0x1b202bff));
        gui.setStyle(c, .text_color_normal, hexColor(0xe6e9efff));
        gui.setStyle(c, .border_color_focused, hexColor(0x3d82f6ff));
        gui.setStyle(c, .base_color_focused, hexColor(0x232a38ff));
        gui.setStyle(c, .text_color_focused, hexColor(0xffffffff));
        gui.setStyle(c, .border_color_pressed, hexColor(0x64c8ffff));
        gui.setStyle(c, .base_color_pressed, hexColor(0x2d3648ff));
        gui.setStyle(c, .text_color_pressed, hexColor(0xffffffff));
        gui.setStyle(c, .border_color_disabled, hexColor(0x222833ff));
        gui.setStyle(c, .base_color_disabled, hexColor(0x141820ff));
        gui.setStyle(c, .text_color_disabled, hexColor(0x5a6270ff));
        gui.setStyle(c, .border_width, 1);
        gui.setStyle(c, .text_padding, 6);
    }
}

// ---------------------------------------------------------------------------
// Text input helper (raygui textBox uses enter/click to toggle edit mode)
// ---------------------------------------------------------------------------

const TextEdit = enum { none, started, stopped };

fn textField(active: anytype, field: @TypeOf(active.*), bounds: rl.Rectangle, buf: []u8) TextEdit {
    const editing = active.* == field;
    if (editing and rl.isMouseButtonPressed(.left) and !rl.checkCollisionPointRec(rl.getMousePosition(), bounds)) {
        const E = @TypeOf(active.*);
        active.* = @as(E, @enumFromInt(0));
        return .stopped;
    }
    if (buf.len == 0) return .none;
    // raygui takes the full buffer capacity and expects a NUL-terminated
    // sentinel slice; keep the last byte zero so the slice stays valid.
    buf[buf.len - 1] = 0;
    if (gui.textBox(bounds, buf[0 .. buf.len - 1 : 0], editing)) {
        if (editing) {
            const E = @TypeOf(active.*);
            active.* = @as(E, @enumFromInt(0));
            return .stopped;
        }
        active.* = field;
        return .started;
    }
    return .none;
}

fn buttonZ(bounds: rl.Rectangle, text: []const u8) bool {
    var buf: [256]u8 = undefined;
    return gui.button(bounds, fmtZ(&buf, "{s}", .{text}));
}

fn checkBoxZ(bounds: rl.Rectangle, text: []const u8, checked: *bool) bool {
    var buf: [256]u8 = undefined;
    return gui.checkBox(bounds, fmtZ(&buf, "{s}", .{text}), checked);
}

fn intField(active: anytype, field: @TypeOf(active.*), bounds: rl.Rectangle, value: *i32, min: i32, max: i32) bool {
    const editing = active.* == field;
    if (gui.valueBox(bounds, "", value, min, max, editing) != 0) {
        if (editing) {
            active.* = @enumFromInt(0);
        } else {
            active.* = field;
        }
    }
    return value.* >= min and value.* <= max;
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

const col_bg = rl.Color{ .r = 0x0e, .g = 0x11, .b = 0x17, .a = 255 };
const col_panel = rl.Color{ .r = 0x15, .g = 0x19, .b = 0x21, .a = 255 };
const col_border = rl.Color{ .r = 0x28, .g = 0x30, .b = 0x3e, .a = 255 };
const col_text = rl.Color{ .r = 0xe6, .g = 0xe9, .b = 0xef, .a = 255 };
const col_muted = rl.Color{ .r = 0x96, .g = 0x9b, .b = 0xa5, .a = 255 };
const col_accent = rl.Color{ .r = 0x64, .g = 0xc8, .b = 0xff, .a = 255 };
const col_good = rl.Color{ .r = 0x3f, .g = 0xd4, .b = 0x7f, .a = 255 };
const col_bad = rl.Color{ .r = 0xff, .g = 0x6b, .b = 0x6b, .a = 255 };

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
    pos_x,
    pos_y,
};

const Launcher = struct {
    io: std.Io,
    gpa: std.mem.Allocator,
    arena: std.mem.Allocator,
    store: *Store,
    cfg: config.Config,
    selected: usize = 0,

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

    fn layoutIndex(self: *Launcher, spec: []const u8) i32 {
        for (self.layouts, 0..) |name, i| {
            if (std.mem.eql(u8, name, spec)) return @intCast(i);
        }
        return -1;
    }

    fn setMsg(self: *Launcher, is_error: bool, comptime fmt: []const u8, args: anytype) void {
        const s = std.fmt.bufPrint(self.msg_buf[0 .. self.msg_buf.len - 1], fmt, args) catch "";
        self.msg_buf[s.len] = 0;
        self.msg_error = is_error;
    }

    fn refreshLayouts(self: *Launcher) void {
        self.layouts = scanLayouts(self.store, self.arena);
    }

    fn setStr(self: *Launcher, dst: *[]const u8, buf: []const u8) bool {
        const s = bufStr(buf);
        if (std.mem.eql(u8, dst.*, s)) return false;
        dst.* = self.arena.dupe(u8, s) catch return false;
        return true;
    }

    fn flushBuffers(self: *Launcher) void {
        if (self.cfg.profiles.len == 0) return;
        const p = self.profile();
        if (self.setStr(&p.name, &self.name_buf)) self.dirty = true;
        if (self.setStr(&p.id, &self.id_buf)) self.dirty = true;
        if (self.setStr(&p.telemetry.host, &self.host_buf)) self.dirty = true;
        if (self.setStr(&p.font, &self.font_buf)) self.dirty = true;
        if (self.setStr(&p.game_exe, &self.exe_buf)) self.dirty = true;
        // Layout text is only taken from the buffer when the user types in it.
        if (self.active == .layout) {
            if (self.setStr(&p.layout, &self.layout_buf)) self.dirty = true;
        }
    }

    fn saveConfig(self: *Launcher, show_msg: bool) bool {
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
        var candidate_buf: [80]u8 = undefined;
        var n: usize = 1;
        while (true) : (n += 1) {
            const cand = if (n == 1)
                std.fmt.allocPrint(self.arena, "{s}", .{slug}) catch return
            else
                std.fmt.allocPrint(self.arena, "{s}-{d}", .{ slug, n }) catch return;
            if (self.cfg.find(cand) == null) {
                candidate_buf[0] = 0;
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
        // Stop a previous instance first (run mode also guards this).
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
                self.status = .{
                    .pid = s.pid,
                    .profile = self.arena.dupe(u8, s.profile) catch "",
                    .layout = self.arena.dupe(u8, s.layout) catch "",
                    .backend = self.arena.dupe(u8, s.backend) catch "",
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

    fn draw(self: *Launcher, tick_ms: u32) void {
        _ = tick_ms;
        const sw = rl.getScreenWidth();
        const sh = rl.getScreenHeight();
        const now = rl.getTime();
        if (now - self.status_timer >= 0.5) {
            self.status_timer = now;
            self.pollStatus();
        }

        rl.beginDrawing();
        rl.clearBackground(col_bg);

        // Header.
        drawText("simdash", 20, 12, 32, col_text);
        drawText("universal sim-racing dashboard launcher", 148, 26, 16, col_muted);

        var head_buf: [256]u8 = undefined;
        if (self.status) |st| {
            const live = if (st.connected) (if (st.race_on orelse false) "live" else "waiting for race") else "no telemetry";
            drawText(fmtZ(&head_buf, "RUNNING  {s}  [{s}]  {s}", .{ st.profile, st.backend, live }), sw - 460, 24, 16, col_good);
            rl.drawCircle(sw - 476, 32, 6, col_good);
        } else {
            drawText("No dashboard running", sw - 260, 24, 16, col_muted);
            rl.drawCircle(sw - 276, 32, 6, col_muted);
        }
        drawPanel(0, 56, @floatFromInt(sw), 2, col_border);

        // ---------------- Left panel: profiles ----------------
        const lp = rect(16, 68, 300, @as(f32, @floatFromInt(sh)) - 84);
        drawPanel(lp.x, lp.y, lp.width, lp.height, col_panel);
        rl.drawRectangleLinesEx(lp, 1, col_border);
        drawText("PROFILES", @intFromFloat(lp.x + 12), @intFromFloat(lp.y + 10), 16, col_accent);

        const list_top = lp.y + 38;
        const list_h = lp.height - 38 - 54;
        const list_rect = rect(lp.x + 8, list_top, lp.width - 16, list_h);
        const mouse = rl.getMousePosition();

        // Scroll wheel over list.
        if (mouse.x >= list_rect.x and mouse.x <= list_rect.x + list_rect.width and
            mouse.y >= list_rect.y and mouse.y <= list_rect.y + list_rect.height)
        {
            self.list_scroll -= @as(i32, @intFromFloat(rl.getMouseWheelMove() * 40));
        }

        const entry_h: f32 = 58;
        const total_h: i32 = @as(i32, @intCast(self.cfg.profiles.len)) * 62;
        const max_scroll: i32 = @max(0, total_h - @as(i32, @intFromFloat(list_h)));
        self.list_scroll = std.math.clamp(self.list_scroll, 0, max_scroll);

        rl.beginScissorMode(@intFromFloat(list_rect.x), @intFromFloat(list_rect.y), @intFromFloat(list_rect.width), @intFromFloat(list_rect.height));
        for (self.cfg.profiles, 0..) |p, i| {
            const ey = list_rect.y + @as(f32, @floatFromInt(i)) * 62 - @as(f32, @floatFromInt(self.list_scroll));
            if (ey + entry_h < list_rect.y or ey > list_rect.y + list_rect.height) continue;
            const er = rect(list_rect.x, ey, list_rect.width, entry_h);
            const hover = rl.checkCollisionPointRec(mouse, er);
            const sel = i == self.selected;
            const running = if (self.status) |st| std.mem.eql(u8, st.profile, p.id) else false;
            const bg = if (sel) rl.Color{ .r = 0x23, .g = 0x2c, .b = 0x3e, .a = 255 } else if (hover) rl.Color{ .r = 0x1b, .g = 0x20, .b = 0x2b, .a = 255 } else rl.Color{ .r = 0x15, .g = 0x19, .b = 0x21, .a = 255 };
            rl.drawRectangleRec(er, bg);
            if (sel) rl.drawRectangleLinesEx(er, 1, col_accent);

            // Game badge.
            const badge = rect(er.x + 8, er.y + 10, 48, 38);
            drawPanel(badge.x, badge.y, badge.width, badge.height, rl.Color{ .r = 0x0e, .g = 0x11, .b = 0x17, .a = 255 });
            rl.drawRectangleLinesEx(badge, 1, col_border);
            const gw = textWidth(p.game.short(), 14);
            drawText(p.game.short(), @intFromFloat(badge.x + (badge.width - @as(f32, @floatFromInt(gw))) * 0.5), @intFromFloat(badge.y + 11), 14, col_accent);

            drawText(p.name, @intFromFloat(er.x + 66), @intFromFloat(er.y + 8), 18, col_text);
            var sub_buf: [160]u8 = undefined;
            drawText(fmtZ(&sub_buf, "{s}  ·  {s}", .{ p.id, p.layout }), @intFromFloat(er.x + 66), @intFromFloat(er.y + 32), 14, col_muted);
            if (running) {
                rl.drawCircle(@intFromFloat(er.x + er.width - 16), @intFromFloat(er.y + 18), 5, col_good);
            }
            if (hover and rl.isMouseButtonPressed(.left)) {
                if (self.selected != i) {
                    _ = self.saveConfig(false);
                    self.selected = i;
                    self.syncFromProfile();
                }
            }
        }
        rl.endScissorMode();

        // List buttons.
        const by = lp.y + lp.height - 44;
        const bw = (lp.width - 24) / 3;
        if (gui.button(rect(lp.x + 8, by, bw - 2, 32), "+ Add")) self.addProfile(false);
        if (gui.button(rect(lp.x + 8 + bw, by, bw - 2, 32), "Duplicate")) self.addProfile(true);
        if (gui.button(rect(lp.x + 8 + bw * 2, by, bw, 32), "Delete")) self.deleteProfile();

        // ---------------- Right panel: profile editor ----------------
        const rp = rect(332, 68, @as(f32, @floatFromInt(sw)) - 348, @as(f32, @floatFromInt(sh)) - 84);
        drawPanel(rp.x, rp.y, rp.width, rp.height, col_panel);
        rl.drawRectangleLinesEx(rp, 1, col_border);
        if (self.cfg.profiles.len == 0) {
            rl.endDrawing();
            return;
        }
        const p = self.profile();
        const rx = rp.x + 20;
        const rw = rp.width - 40;
        const left_w: f32 = 300;
        const c2x = rx + 430;
        const c2w = rw - 430;
        const fh: f32 = 28;

        drawText(fmtZ(&head_buf, "PROFILE  ·  {s}", .{p.id}), @intFromFloat(rx), @intFromFloat(rp.y + 10), 16, col_accent);

        // Row 1: name + id.
        var y: f32 = rp.y + 40;
        drawText("Name", @intFromFloat(rx), @intFromFloat(y + 6), 16, col_muted);
        _ = textField(&self.active, .name, rect(rx + 80, y, left_w - 80, fh), &self.name_buf);
        drawText("ID", @intFromFloat(c2x), @intFromFloat(y + 6), 16, col_muted);
        _ = textField(&self.active, .id, rect(c2x + 40, y, c2w - 40, fh), &self.id_buf);

        // Row 2: game + units.
        y += 38;
        drawText("Game", @intFromFloat(rx), @intFromFloat(y + 6), 16, col_muted);
        var game_idx: i32 = @intFromEnum(p.game);
        {
            var sb: StrBuf = .{};
            sb.init();
            for (config.Game.all(), 0..) |g, i| {
                if (i > 0) sb.sep();
                sb.add(g.name());
            }
            if (gui.comboBox(rect(rx + 80, y, left_w - 80, fh), sb.z(), &game_idx) != 0) {
                // value changed reported as nonzero
            }
            if (game_idx >= 0 and game_idx < 4 and @as(config.Game, @enumFromInt(@as(u2, @intCast(game_idx)))) != p.game) {
                p.game = @enumFromInt(@as(u2, @intCast(game_idx)));
                self.dirty = true;
            }
        }
        drawText("Units", @intFromFloat(c2x), @intFromFloat(y + 6), 16, col_muted);
        var unit_idx: i32 = @intFromEnum(p.units);
        if (gui.comboBox(rect(c2x + 60, y, c2w - 60, fh), "Metric;Imperial", &unit_idx) != 0) {}
        if (unit_idx == 0 and p.units != .metric) {
            p.units = .metric;
            self.dirty = true;
        } else if (unit_idx == 1 and p.units != .imperial) {
            p.units = .imperial;
            self.dirty = true;
        }

        // Row 3: layout combo + refresh.
        y += 38;
        drawText("Layout", @intFromFloat(rx), @intFromFloat(y + 6), 16, col_muted);
        {
            var sb: StrBuf = .{};
            sb.init();
            var cur_idx: i32 = -1;
            for (self.layouts, 0..) |name, i| {
                if (i > 0) sb.sep();
                sb.add(name);
                if (std.mem.eql(u8, name, p.layout)) cur_idx = @intCast(i);
            }
            if (cur_idx < 0) {
                // Current layout is a custom path or missing file: append so it is visible.
                sb.sep();
                sb.add(p.layout);
                cur_idx = @intCast(self.layouts.len);
            }
            self.layout_combo = cur_idx;
            if (gui.comboBox(rect(rx + 80, y, rw - 180, fh), sb.z(), &self.layout_combo) != 0) {
                if (self.layout_combo != cur_idx) {
                    const idx: usize = @intCast(@max(0, self.layout_combo));
                    if (idx < self.layouts.len) {
                        p.layout = self.layouts[idx];
                    } else {
                        p.layout = self.arena.dupe(u8, bufStr(&self.layout_buf)) catch p.layout;
                    }
                    setBuf(&self.layout_buf, p.layout);
                    self.dirty = true;
                }
            }
        }
        if (gui.button(rect(rx + rw - 90, y, 90, fh), "Refresh")) {
            self.refreshLayouts();
            self.setMsg(false, "Layout list refreshed.", .{});
        }

        // Row 4: font path.
        y += 38;
        drawText("Font", @intFromFloat(rx), @intFromFloat(y + 6), 16, col_muted);
        _ = textField(&self.active, .font, rect(rx + 80, y, rw - 80, fh), &self.font_buf);

        // Telemetry section.
        y += 46;
        drawText("TELEMETRY", @intFromFloat(rx), @intFromFloat(y), 16, col_accent);
        drawPanel(rx, y + 24, rw, 1, col_border);
        y += 36;
        drawText("Host", @intFromFloat(rx), @intFromFloat(y + 6), 16, col_muted);
        _ = textField(&self.active, .host, rect(rx + 80, y, left_w - 80, fh), &self.host_buf);
        drawText("Port", @intFromFloat(c2x), @intFromFloat(y + 6), 16, col_muted);
        var port_i: i32 = @intCast(p.telemetry.port);
        if (intField(&self.active, .port, rect(c2x + 60, y, 120, fh), &port_i, 0, 65535)) {
            const np: u16 = @intCast(std.math.clamp(port_i, 0, 65535));
            if (np != p.telemetry.port) {
                p.telemetry.port = np;
                self.dirty = true;
            }
        } else {
            p.telemetry.port = @intCast(std.math.clamp(port_i, 0, 65535));
            self.dirty = true;
        }
        var only_racing = p.telemetry.only_racing;
        if (gui.checkBox(rect(c2x + 200, y, 24, 24), "Only while racing", &only_racing)) {
            p.telemetry.only_racing = only_racing;
            self.dirty = true;
        }

        // Display section.
        y += 46;
        drawText("DISPLAY", @intFromFloat(rx), @intFromFloat(y), 16, col_accent);
        drawPanel(rx, y + 24, rw, 1, col_border);
        y += 36;
        drawText("Monitor", @intFromFloat(rx), @intFromFloat(y + 6), 16, col_muted);
        {
            var sb: StrBuf = .{};
            sb.init();
            sb.add("Auto (lowest)");
            const mc = rl.getMonitorCount();
            var i: i32 = 0;
            while (i < mc and i < 8) : (i += 1) {
                sb.sep();
                var nb: [32]u8 = undefined;
                const mname = rl.getMonitorName(i);
                sb.addFmt("{s} {d} ({d}x{d})", .{ fmtZ(&nb, "Monitor", .{}), i + 1, rl.getMonitorWidth(i), rl.getMonitorHeight(i) });
                _ = mname;
            }
            var mon_idx: i32 = if (p.display.monitor < 0) 0 else p.display.monitor + 1;
            if (gui.comboBox(rect(rx + 80, y, left_w - 80, fh), sb.z(), &mon_idx) != 0) {}
            const new_mon: i32 = if (mon_idx <= 0) -1 else mon_idx - 1;
            if (new_mon != p.display.monitor) {
                p.display.monitor = new_mon;
                self.dirty = true;
            }
        }
        drawText("FPS", @intFromFloat(c2x), @intFromFloat(y + 6), 16, col_muted);
        var fps_i: i32 = p.display.fps;
        if (intField(&self.active, .fps, rect(c2x + 60, y, 100, fh), &fps_i, 0, 480)) {
            if (fps_i != p.display.fps) {
                p.display.fps = fps_i;
                self.dirty = true;
            }
        } else {
            p.display.fps = std.math.clamp(fps_i, 0, 480);
            self.dirty = true;
        }

        // Row: size.
        y += 38;
        drawText("Width", @intFromFloat(rx), @intFromFloat(y + 6), 16, col_muted);
        var w_i: i32 = p.display.width;
        if (intField(&self.active, .width, rect(rx + 80, y, 110, fh), &w_i, 64, 7680)) {
            if (w_i != p.display.width) {
                p.display.width = w_i;
                self.dirty = true;
            }
        } else {
            p.display.width = std.math.clamp(w_i, 64, 7680);
            self.dirty = true;
        }
        drawText("Height", @intFromFloat(c2x), @intFromFloat(y + 6), 16, col_muted);
        var h_i: i32 = p.display.height;
        if (intField(&self.active, .height, rect(c2x + 60, y, 110, fh), &h_i, 64, 4320)) {
            if (h_i != p.display.height) {
                p.display.height = h_i;
                self.dirty = true;
            }
        } else {
            p.display.height = std.math.clamp(h_i, 64, 4320);
            self.dirty = true;
        }

        // Row: position.
        y += 38;
        var has_pos = p.display.x != null and p.display.y != null;
        if (gui.checkBox(rect(rx, y + 2, 24, 24), "Custom position", &has_pos)) {
            if (has_pos) {
                p.display.x = 0;
                p.display.y = 0;
            } else {
                p.display.x = null;
                p.display.y = null;
            }
            self.dirty = true;
        }
        drawText("X", @intFromFloat(c2x), @intFromFloat(y + 6), 16, col_muted);
        var px_i: i32 = p.display.x orelse 0;
        var py_i: i32 = p.display.y orelse 0;
        if (has_pos) {
            if (intField(&self.active, .pos_x, rect(c2x + 30, y, 110, fh), &px_i, -10000, 10000)) {
                if (p.display.x == null or p.display.x.? != px_i) {
                    p.display.x = px_i;
                    self.dirty = true;
                }
            } else {
                p.display.x = px_i;
                self.dirty = true;
            }
        } else {
            _ = intField(&self.active, .pos_x, rect(c2x + 30, y, 110, fh), &px_i, -10000, 10000);
        }
        drawText("Y", @intFromFloat(c2x + 160), @intFromFloat(y + 6), 16, col_muted);
        if (has_pos) {
            if (intField(&self.active, .pos_y, rect(c2x + 190, y, 110, fh), &py_i, -10000, 10000)) {
                if (p.display.y == null or p.display.y.? != py_i) {
                    p.display.y = py_i;
                    self.dirty = true;
                }
            } else {
                p.display.y = py_i;
                self.dirty = true;
            }
        } else {
            _ = intField(&self.active, .pos_y, rect(c2x + 190, y, 110, fh), &py_i, -10000, 10000);
        }

        // Row: window flags.
        y += 38;
        var borderless = p.display.borderless;
        if (gui.checkBox(rect(rx, y, 24, 24), "Borderless", &borderless)) {
            p.display.borderless = borderless;
            self.dirty = true;
        }
        var topmost = p.display.always_on_top;
        if (gui.checkBox(rect(rx + 160, y, 24, 24), "Always on top", &topmost)) {
            p.display.always_on_top = topmost;
            self.dirty = true;
        }
        var hide_cur = p.display.hide_cursor;
        if (gui.checkBox(rect(rx + 340, y, 24, 24), "Hide cursor", &hide_cur)) {
            p.display.hide_cursor = hide_cur;
            self.dirty = true;
        }

        // Advanced section.
        y += 46;
        drawText("ADVANCED", @intFromFloat(rx), @intFromFloat(y), 16, col_accent);
        drawPanel(rx, y + 24, rw, 1, col_border);
        y += 36;
        drawText("Game exe", @intFromFloat(rx), @intFromFloat(y + 6), 16, col_muted);
        _ = textField(&self.active, .game_exe, rect(rx + 90, y, rw - 90, fh), &self.exe_buf);

        // Info line.
        y += 40;
        var info_buf: [256]u8 = undefined;
        const info = fmtZ(&info_buf, "Layout file: data/layouts/{s}.sdash.json", .{p.layout});
        drawText(info, @intFromFloat(rx), @intFromFloat(y), 14, col_muted);

        self.flushBuffers();

        // ---------------- Bottom action bar ----------------
        const bar_y = rp.y + rp.height - 54;
        drawPanel(rx, bar_y - 12, rw, 1, col_border);
        const running = self.runningPid() != null;
        const launch_label = if (running) "Stop Dashboard" else "Launch Dashboard";
        if (gui.button(rect(rx, bar_y, 190, 38), launch_label)) {
            if (running) self.stopRunning() else self.launchSelected();
        }
        if (gui.button(rect(rx + 200, bar_y, 150, 38), "Edit Layout")) self.editSelected();
        if (gui.button(rect(rx + 360, bar_y, 110, 38), "Save")) {
            _ = self.saveConfig(true);
        }
        if (gui.button(rect(rx + 480, bar_y, 110, 38), "Reload")) {
            self.cfg = loadConfigSafe(self.store, self.arena);
            if (self.cfg.findIndex(self.cfg.active)) |idx| self.selected = idx else self.selected = 0;
            if (self.selected >= self.cfg.profiles.len) self.selected = 0;
            self.dirty = false;
            self.syncFromProfile();
            self.setMsg(false, "Config reloaded.", .{});
        }
        if (gui.button(rect(rx + 600, bar_y, 120, 38), "Open Data")) self.openDataFolder();

        var status_buf: [256]u8 = undefined;
        if (self.msg_buf[0] != 0) {
            drawText(bufStr(&self.msg_buf), @intFromFloat(rx + 735), @intFromFloat(bar_y + 12), 16, if (self.msg_error) col_bad else col_good);
        } else if (self.dirty) {
            drawText("Unsaved changes", @intFromFloat(rx + 735), @intFromFloat(bar_y + 12), 16, col_accent);
        } else {
            drawText(fmtZ(&status_buf, "Ready", .{}), @intFromFloat(rx + 735), @intFromFloat(bar_y + 12), 16, col_muted);
        }

        rl.endDrawing();
    }
};

fn modeLauncher(init: std.process.Init) !void {
    const io = init.io;
    var store = Store.init(io, init.gpa) catch |err| fail(io, "cannot prepare data dir: {s}", .{@errorName(err)});
    defer store.deinit();
    builtins.ensureFiles(init.arena.allocator(), &store) catch {};

    rl.setConfigFlags(.{ .window_resizable = false, .vsync_hint = true });
    rl.initWindow(1180, 760, "simdash launcher");
    defer rl.closeWindow();
    rl.setTargetFPS(60);
    applyDarkStyle();
    ui_font.init(&store);
    defer ui_font.deinit();

    var launcher = Launcher.create(init, &store) catch |err| fail(io, "launcher init failed: {s}", .{@errorName(err)});
    while (!rl.windowShouldClose()) {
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
