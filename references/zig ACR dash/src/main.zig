const std = @import("std");
const ac = @import("ac.zig");
const gui = @import("gui.zig");
const units = @import("units.zig");

const default_font = "C:/Windows/Fonts/arialbd.ttf";

const Config = struct {
    units: units.Units = .imperial,
    font_path: []const u8 = default_font,
    window_x: i32 = 0,
    window_y: i32 = 0,
    has_pos: bool = false,
    monitor: ?i32 = null,
};

fn parseArgs(args: []const []const u8) !Config {
    var cfg = Config{};
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const a = args[i];
        if (std.mem.eql(u8, a, "--metric")) {
            cfg.units = .metric;
        } else if (std.mem.eql(u8, a, "--imperial")) {
            cfg.units = .imperial;
        } else if (std.mem.eql(u8, a, "--font")) {
            i += 1;
            if (i >= args.len) return error.MissingFontValue;
            cfg.font_path = args[i];
        } else if (std.mem.eql(u8, a, "--monitor")) {
            i += 1;
            if (i >= args.len) return error.MissingMonitorValue;
            cfg.monitor = try std.fmt.parseInt(i32, args[i], 10);
        } else if (std.mem.eql(u8, a, "--pos")) {
            i += 1;
            if (i >= args.len) return error.MissingPosValue;
            var iter = std.mem.splitScalar(u8, args[i], ',');
            const xs = iter.next() orelse return error.InvalidPos;
            const ys = iter.next() orelse return error.InvalidPos;
            cfg.window_x = try std.fmt.parseInt(i32, xs, 10);
            cfg.window_y = try std.fmt.parseInt(i32, ys, 10);
            cfg.has_pos = true;
        } else if (std.mem.eql(u8, a, "--help")) {
            return error.ShowHelp;
        } else {
            return error.UnknownArg;
        }
    }
    return cfg;
}

fn printHelp(io: std.Io) !void {
    var stdout_buffer: [4096]u8 = undefined;
    var stdout_file_writer: std.Io.File.Writer = .init(.stdout(), io, &stdout_buffer);
    const stdout = &stdout_file_writer.interface;
    try stdout.writeAll(
        \\ACR dashboard - Assetto Corsa Rally shared-memory telemetry
        \\
        \\Usage:
        \\  zig build run -- [options]
        \\
        \\Options:
        \\  --imperial           mph, degF tyre temps (default)
        \\  --metric             km/h, degC tyre temps
        \\                       (tyre pressures are always shown in PSI)
        \\  --font PATH          TTF for dashboard text
        \\  --pos X,Y            Window position (overrides monitor placement)
        \\  --monitor N          Monitor index (default: lowest monitor,
        \\                       i.e. the USB-C dash below the main screen)
        \\
        \\No game-side setup needed: ACR publishes shared memory itself.
        \\For a raw field dump while in a stage: zig build probe
        \\
    );
    try stdout.flush();
}

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);

    const cfg = parseArgs(args) catch |e| switch (e) {
        error.ShowHelp => {
            try printHelp(init.io);
            return;
        },
        else => return e,
    };

    var reader = try ac.Reader.init(arena);
    defer reader.deinit();

    const font_buf = try arena.alloc(u8, cfg.font_path.len + 1);
    @memcpy(font_buf[0..cfg.font_path.len], cfg.font_path);
    font_buf[cfg.font_path.len] = 0;
    const font_z: [:0]u8 = font_buf[0..cfg.font_path.len :0];

    var g = try gui.Gui.init(.{}, font_z, cfg.monitor);
    defer g.deinit();

    const rl = @import("raylib");
    if (cfg.has_pos) rl.setWindowPosition(cfg.window_x, cfg.window_y);

    var telemetry: ac.Telemetry = .{};
    var frame: u32 = 0;
    while (!g.shouldClose()) : (frame += 1) {
        reader.snapshot(&telemetry, frame);
        g.draw(telemetry, cfg.units);
    }
}
