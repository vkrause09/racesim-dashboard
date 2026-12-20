//! Global configuration and per-game profiles, stored in `data/config.json`.

const std = @import("std");
const Store = @import("paths.zig").Store;
const units = @import("units.zig");

pub const config_file = "config.json";

pub const Game = enum {
    fh6,
    ac,
    acr,
    demo,

    pub fn name(self: Game) []const u8 {
        return switch (self) {
            .fh6 => "Forza Horizon 6",
            .ac => "Assetto Corsa",
            .acr => "Assetto Corsa Rally",
            .demo => "Demo (no game)",
        };
    }

    pub fn short(self: Game) []const u8 {
        return switch (self) {
            .fh6 => "FH6",
            .ac => "AC",
            .acr => "ACR",
            .demo => "DEMO",
        };
    }

    pub fn defaultLayout(self: Game) []const u8 {
        return switch (self) {
            .fh6 => "fh6-track",
            else => "acr-rally",
        };
    }

    pub fn defaultPort(self: Game) u16 {
        return switch (self) {
            .fh6 => 20067,
            else => 0,
        };
    }

    pub fn all() [4]Game {
        return .{ .fh6, .ac, .acr, .demo };
    }
};

pub const Display = struct {
    /// -1 = automatic (lowest monitor, matching the original dashboards).
    monitor: i32 = -1,
    width: i32 = 1024,
    height: i32 = 600,
    x: ?i32 = null,
    y: ?i32 = null,
    borderless: bool = false,
    always_on_top: bool = false,
    fps: i32 = 60,
    hide_cursor: bool = true,
    /// Keep width/height at a fixed editable aspect ratio.
    lock_aspect: bool = false,
    aspect_w: i32 = 16,
    aspect_h: i32 = 9,
};

/// UI theme shared by the launcher and editor.
pub const Theme = struct {
    /// Path to a UI TTF (empty = bundled/system default).
    font: []const u8 = "",
    bg: []const u8 = "#0e1117",
    panel: []const u8 = "#151921",
    border: []const u8 = "#28303e",
    text: []const u8 = "#e6e9ef",
    muted: []const u8 = "#969ba5",
    accent: []const u8 = "#64c8ff",
    good: []const u8 = "#3fd47f",
    bad: []const u8 = "#ff6b6b",
};

pub const TelemetryCfg = struct {
    host: []const u8 = "127.0.0.1",
    port: u16 = 20067,
    /// Ignore packets while not in a race/session.
    only_racing: bool = false,
};

pub const Profile = struct {
    id: []const u8 = "",
    name: []const u8 = "",
    game: Game = .fh6,
    layout: []const u8 = "",
    units: units.System = .imperial,
    /// Empty = the built-in default font.
    font: []const u8 = "",
    display: Display = .{},
    telemetry: TelemetryCfg = .{},
    /// Optional game executable, launched before the dashboard.
    game_exe: []const u8 = "",
};

pub const Config = struct {
    version: u32 = 1,
    /// Profile used when the launcher starts.
    active: []const u8 = "",
    theme: Theme = .{},
    profiles: []Profile = &.{},

    pub fn find(self: *const Config, id: []const u8) ?*Profile {
        for (self.profiles) |*p| {
            if (std.mem.eql(u8, p.id, id)) return p;
        }
        return null;
    }

    pub fn findIndex(self: *const Config, id: []const u8) ?usize {
        for (self.profiles, 0..) |p, i| {
            if (std.mem.eql(u8, p.id, id)) return i;
        }
        return null;
    }
};

pub fn defaultConfig(allocator: std.mem.Allocator) !Config {
    const profiles = try allocator.alloc(Profile, 4);

    profiles[0] = .{
        .id = try allocator.dupe(u8, "fh6"),
        .name = try allocator.dupe(u8, "Forza Horizon 6"),
        .game = .fh6,
        .layout = try allocator.dupe(u8, "fh6-track"),
        .telemetry = .{ .port = 20067 },
    };
    profiles[1] = .{
        .id = try allocator.dupe(u8, "ac"),
        .name = try allocator.dupe(u8, "Assetto Corsa"),
        .game = .ac,
        .layout = try allocator.dupe(u8, "acr-rally"),
    };
    profiles[2] = .{
        .id = try allocator.dupe(u8, "acr"),
        .name = try allocator.dupe(u8, "Assetto Corsa Rally"),
        .game = .acr,
        .layout = try allocator.dupe(u8, "acr-rally"),
    };
    profiles[3] = .{
        .id = try allocator.dupe(u8, "demo"),
        .name = try allocator.dupe(u8, "Demo (no game)"),
        .game = .demo,
        .layout = try allocator.dupe(u8, "acr-rally"),
    };

    return .{
        .version = 1,
        .active = try allocator.dupe(u8, "fh6"),
        .profiles = profiles,
    };
}

pub fn load(store: *const Store, arena: std.mem.Allocator) !Config {
    const bytes = store.readAlloc(config_file, 1 * 1024 * 1024) catch |err| switch (err) {
        error.FileNotFound => return defaultConfig(arena),
        else => return err,
    };
    defer store.gpa.free(bytes);

    const cfg = try std.json.parseFromSliceLeaky(Config, arena, bytes, .{
        .ignore_unknown_fields = true,
        .allocate = .alloc_always,
    });
    try validate(cfg);
    return cfg;
}

pub fn save(store: *const Store, cfg: *const Config) !void {
    var out: std.Io.Writer.Allocating = .init(store.gpa);
    defer out.deinit();
    try std.json.Stringify.value(cfg, .{ .whitespace = .indent_2 }, &out.writer);
    const bytes = try out.toOwnedSlice();
    defer store.gpa.free(bytes);
    try store.writeAtomic(config_file, bytes);
}

pub const ValidationError = error{
    EmptyProfileId,
    DuplicateProfileId,
    EmptyLayout,
    InvalidPort,
    InvalidSize,
    InvalidFps,
    NoProfiles,
};

pub fn validate(cfg: Config) ValidationError!void {
    if (cfg.profiles.len == 0) return error.NoProfiles;
    for (cfg.profiles, 0..) |p, i| {
        if (p.id.len == 0) return error.EmptyProfileId;
        if (p.layout.len == 0) return error.EmptyLayout;
        if (p.game == .fh6 and p.telemetry.port == 0) return error.InvalidPort;
        if (p.display.width < 64 or p.display.height < 64) return error.InvalidSize;
        if (p.display.aspect_w < 1 or p.display.aspect_h < 1) return error.InvalidSize;
        if (p.display.fps < 0 or p.display.fps > 480) return error.InvalidFps;
        for (cfg.profiles[0..i]) |other| {
            if (std.mem.eql(u8, other.id, p.id)) return error.DuplicateProfileId;
        }
    }
}

pub fn validationMessage(err: ValidationError) []const u8 {
    return switch (err) {
        error.EmptyProfileId => "A profile has an empty id.",
        error.DuplicateProfileId => "Two profiles share the same id.",
        error.EmptyLayout => "A profile has no layout selected.",
        error.InvalidPort => "A Forza profile needs a UDP port between 1 and 65535.",
        error.InvalidSize => "A profile window is smaller than 64x64.",
        error.InvalidFps => "A profile FPS cap is out of range.",
        error.NoProfiles => "The config has no profiles.",
    };
}

/// Slug used when creating new profiles from a name.
pub fn slugify(buf: []u8, name: []const u8) []const u8 {
    var n: usize = 0;
    var last_dash = true;
    for (name) |ch| {
        if (n >= buf.len) break;
        const c = std.ascii.toLower(ch);
        if (std.ascii.isAlphanumeric(c)) {
            buf[n] = c;
            n += 1;
            last_dash = false;
        } else if (!last_dash) {
            buf[n] = '-';
            n += 1;
            last_dash = true;
        }
    }
    while (n > 0 and buf[n - 1] == '-') n -= 1;
    if (n == 0) {
        const fallback = "profile";
        @memcpy(buf[0..fallback.len], fallback);
        n = fallback.len;
    }
    return buf[0..n];
}

test "default config is valid" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const cfg = try defaultConfig(arena.allocator());
    try validate(cfg);
    try std.testing.expect(cfg.profiles.len == 4);
    try std.testing.expect(cfg.find("fh6") != null);
}

test "slugify" {
    var buf: [64]u8 = undefined;
    try std.testing.expectEqualStrings("forza-horizon-6", slugify(&buf, "Forza Horizon 6"));
    try std.testing.expectEqualStrings("acr", slugify(&buf, "  ACR  "));
    try std.testing.expectEqualStrings("profile", slugify(&buf, "!!!"));
}

test "json round trip" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const cfg = try defaultConfig(arena.allocator());

    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    try std.json.Stringify.value(&cfg, .{ .whitespace = .indent_2 }, &out.writer);

    const parsed = try std.json.parseFromSliceLeaky(Config, arena.allocator(), out.writer.buffered(), .{
        .ignore_unknown_fields = true,
        .allocate = .alloc_always,
    });
    try std.testing.expectEqualStrings("fh6", parsed.profiles[0].id);
    try std.testing.expect(parsed.profiles[0].game == .fh6);
    try std.testing.expectEqual(@as(u16, 20067), parsed.profiles[0].telemetry.port);
    try std.testing.expect(parsed.profiles[1].game == .ac);
}
