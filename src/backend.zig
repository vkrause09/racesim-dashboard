//! Backend factory: picks the telemetry source for a profile's game.

const std = @import("std");
const tel = @import("telemetry.zig");
const config = @import("config.zig");
const forza = @import("backends/forza.zig");
const assetto = @import("backends/assetto.zig");
const demo = @import("backends/demo.zig");

pub const Kind = enum { forza, assetto, demo };

pub const Options = struct {
    game: config.Game,
    host: []const u8 = "127.0.0.1",
    port: u16 = forza.default_port,
    only_racing: bool = false,
    /// Assetto variant; auto detects AC1 vs ACR from shared memory.
    variant: assetto.Variant = .auto,
};

pub fn kindFor(game: config.Game) Kind {
    return switch (game) {
        .fh6 => .forza,
        .ac, .acr => .assetto,
        .demo => .demo,
    };
}

pub const Backend = struct {
    io: std.Io,
    inner: union(Kind) {
        forza: forza.Backend,
        assetto: assetto.Backend,
        demo: demo.Backend,
    },

    pub fn init(io: std.Io, allocator: std.mem.Allocator, opts: Options) !Backend {
        return switch (kindFor(opts.game)) {
            .forza => .{
                .io = io,
                .inner = .{ .forza = try forza.Backend.init(io, .{
                    .host = opts.host,
                    .port = opts.port,
                    .only_racing = opts.only_racing,
                }) },
            },
            .assetto => .{
                .io = io,
                .inner = .{ .assetto = try assetto.Backend.init(allocator, .{
                    .variant = switch (opts.game) {
                        .ac => .ac,
                        .acr => .acr,
                        else => opts.variant,
                    },
                }) },
            },
            .demo => .{ .io = io, .inner = .{ .demo = demo.Backend.init() } },
        };
    }

    pub fn deinit(self: *Backend) void {
        switch (self.inner) {
            .forza => |*b| b.deinit(),
            .assetto => |*b| b.deinit(),
            .demo => |*b| b.deinit(),
        }
    }

    pub fn poll(self: *Backend, out: *tel.Telemetry) void {
        switch (self.inner) {
            .forza => |*b| b.poll(out),
            .assetto => |*b| b.poll(out),
            .demo => |*b| b.poll(out),
        }
    }

    pub fn name(self: *const Backend) []const u8 {
        return switch (self.inner) {
            .forza => |*b| b.name(),
            .assetto => |*b| b.name(),
            .demo => |*b| b.name(),
        };
    }

    pub fn forzaBackend(self: *Backend) ?*forza.Backend {
        return switch (self.inner) {
            .forza => |*b| b,
            else => null,
        };
    }

    pub fn assettoBackend(self: *Backend) ?*assetto.Backend {
        return switch (self.inner) {
            .assetto => |*b| b,
            else => null,
        };
    }
};

test "backend kind mapping" {
    try std.testing.expect(kindFor(.fh6) == .forza);
    try std.testing.expect(kindFor(.ac) == .assetto);
    try std.testing.expect(kindFor(.acr) == .assetto);
    try std.testing.expect(kindFor(.demo) == .demo);
}
