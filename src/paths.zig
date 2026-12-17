//! Data directory resolution and small file helpers.
//!
//! Everything lives in `data/` next to the executable:
//!   data/config.json
//!   data/layouts/*.sdash.json
//!   data/assets/
//!   data/logs/

const std = @import("std");
const builtin = @import("builtin");

pub const max_file_bytes = 4 * 1024 * 1024;

pub const Store = struct {
    io: std.Io,
    gpa: std.mem.Allocator,
    data_dir: []const u8,

    pub fn init(io: std.Io, gpa: std.mem.Allocator) !Store {
        const exe_dir = try exeDir(io, gpa);
        defer gpa.free(exe_dir);
        const data_dir = try std.fs.path.join(gpa, &.{ exe_dir, "data" });
        errdefer gpa.free(data_dir);

        var store: Store = .{ .io = io, .gpa = gpa, .data_dir = data_dir };
        try store.ensureDir("");
        try store.ensureDir("layouts");
        try store.ensureDir("assets");
        try store.ensureDir("assets/images");
        try store.ensureDir("logs");
        return store;
    }

    pub fn deinit(self: *Store) void {
        self.gpa.free(self.data_dir);
    }

    pub fn path(self: *const Store, sub: []const u8) ![]u8 {
        if (sub.len == 0) return self.gpa.dupe(u8, self.data_dir);
        return std.fs.path.join(self.gpa, &.{ self.data_dir, sub });
    }

    pub fn ensureDir(self: *const Store, sub: []const u8) !void {
        const p = try self.path(sub);
        defer self.gpa.free(p);
        std.Io.Dir.cwd().createDirPath(self.io, p) catch |err| switch (err) {
            error.PathAlreadyExists => {},
            else => return err,
        };
    }

    pub fn exists(self: *const Store, sub: []const u8) bool {
        const p = self.path(sub) catch return false;
        defer self.gpa.free(p);
        std.Io.Dir.cwd().access(self.io, p, .{}) catch return false;
        return true;
    }

    pub fn readAlloc(self: *const Store, sub: []const u8, limit: usize) ![]u8 {
        const p = try self.path(sub);
        defer self.gpa.free(p);
        return std.Io.Dir.cwd().readFileAlloc(self.io, p, self.gpa, .limited(limit));
    }

    pub fn readAllocZ(self: *const Store, sub: []const u8, limit: usize) ![:0]u8 {
        const p = try self.path(sub);
        defer self.gpa.free(p);
        return std.Io.Dir.cwd().readFileAllocOptions(self.io, p, self.gpa, .limited(limit), .of(u8), 0);
    }

    pub fn write(self: *const Store, sub: []const u8, bytes: []const u8) !void {
        const p = try self.path(sub);
        defer self.gpa.free(p);
        try std.Io.Dir.cwd().writeFile(self.io, .{ .sub_path = p, .data = bytes });
    }

    /// Writes via a temp file + rename so a crash cannot truncate the original.
    pub fn writeAtomic(self: *const Store, sub: []const u8, bytes: []const u8) !void {
        const tmp_sub = try std.fmt.allocPrint(self.gpa, "{s}.tmp", .{sub});
        defer self.gpa.free(tmp_sub);
        try self.write(tmp_sub, bytes);

        const tmp = try self.path(tmp_sub);
        defer self.gpa.free(tmp);
        const dst = try self.path(sub);
        defer self.gpa.free(dst);
        try std.Io.Dir.renameAbsolute(tmp, dst, self.io);
    }

    pub fn absolute(self: *const Store, sub: []const u8) ![]u8 {
        return self.path(sub);
    }
};

pub fn exePath(io: std.Io, allocator: std.mem.Allocator) ![]u8 {
    if (builtin.os.tag == .windows) {
        var buf: [std.fs.max_path_bytes]u16 = undefined;
        const n = GetModuleFileNameW(null, &buf, @intCast(buf.len));
        if (n > 0 and n < buf.len) {
            return try std.unicode.utf16LeToUtf8Alloc(allocator, buf[0..n]);
        }
    }
    const cwd = try std.process.currentPathAlloc(io, allocator);
    defer allocator.free(cwd);
    return allocator.dupe(u8, cwd);
}

fn exeDir(io: std.Io, allocator: std.mem.Allocator) ![]const u8 {
    const exe = try exePath(io, allocator);
    defer allocator.free(exe);
    const dir = std.fs.path.dirname(exe) orelse ".";
    return allocator.dupe(u8, dir);
}

extern "kernel32" fn GetModuleFileNameW(hModule: ?*anyopaque, lpFilename: [*]u16, nSize: u32) u32;

test "path join" {
    const gpa = std.testing.allocator;
    const p = try std.fs.path.join(gpa, &.{ "a", "b", "c.json" });
    defer gpa.free(p);
    try std.testing.expect(p.len > 0);
}
