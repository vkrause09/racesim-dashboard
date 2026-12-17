const std = @import("std");
const rl = @import("raylib");

/// AC/ACC/ACR gear encoding: 0 = reverse, 1 = neutral, 2.. = 1st gear up.
pub fn gearString(buf: []u8, gear: i32) []const u8 {
    if (gear <= 0) return "R";
    if (gear == 1) return "N";
    return std.fmt.bufPrint(buf, "{d}", .{gear - 1}) catch "?";
}

pub fn formatLapTime(seconds: f32, buf: []u8) []const u8 {
    if (seconds <= 0) return "--:--.---";
    const total_ms: u32 = @intFromFloat(seconds * 1000.0);
    const minutes = total_ms / 60000;
    const secs = (total_ms / 1000) % 60;
    const millis = total_ms % 1000;
    return std.fmt.bufPrint(buf, "{d}:{d:0>2}.{d:0>3}", .{ minutes, secs, millis }) catch "?";
}

pub fn rpmRatio(rpm: f32, max_rpm: f32) f32 {
    const max = @max(100.0, max_rpm);
    return std.math.clamp(rpm / max, 0.0, 1.0);
}

pub fn getRatio(unit: f32, max_unit: f32) f32 {
    if (max_unit <= 0) return 0;
    return std.math.clamp(unit / max_unit, 0.0, 1.0);
}

pub fn rpmColor(ratio: f32) rl.Color {
    if (ratio < 0.7) {
        const t = ratio / 0.7;
        return .{ .r = @intFromFloat(255 * t), .g = 255, .b = 0, .a = 255 };
    }
    if (ratio < 0.9) {
        const t = (ratio - 0.7) / 0.2;
        return .{ .r = 255, .g = @intFromFloat(255 * (1 - t)), .b = 0, .a = 255 };
    }
    const t = (ratio - 0.9) / 0.1;
    return .{ .r = 255, .g = @intFromFloat(100 * (1 - t)), .b = 0, .a = 255 };
}

/// Expects Celsius. Full heat spectrum: blue (cold) -> cyan/green
/// (working) -> yellow -> red (overheated).
pub fn tyreTempColor(temp_c: f32) rl.Color {
    if (temp_c < 60) {
        const t = @max(0.0, temp_c / 60.0);
        return .{ .r = @intFromFloat(50 * t), .g = @intFromFloat(100 * t), .b = 255, .a = 255 };
    }
    if (temp_c < 85) {
        const t = (temp_c - 60) / 25.0;
        return .{ .r = 0, .g = @intFromFloat(180 + 75 * t), .b = @intFromFloat(255 * (1 - t)), .a = 255 };
    }
    if (temp_c < 105) {
        const t = (temp_c - 85) / 20.0;
        return .{ .r = @intFromFloat(200 * t), .g = 255, .b = 0, .a = 255 };
    }
    if (temp_c < 120) {
        const t = (temp_c - 105) / 15.0;
        return .{ .r = 255, .g = @intFromFloat(255 * (1 - t)), .b = 0, .a = 255 };
    }
    return .{ .r = 255, .g = 0, .b = 0, .a = 255 };
}

/// Brake temperature colour scale (Celsius, much hotter than tyres):
/// blue (cold) -> cyan/green -> yellow -> red (glowing).
pub fn brakeTempColor(temp_c: f32) rl.Color {
    if (temp_c < 150) {
        const t = @max(0.0, temp_c / 150.0);
        return .{ .r = @intFromFloat(50 * t), .g = @intFromFloat(100 + 80 * t), .b = 255, .a = 255 };
    }
    if (temp_c < 350) {
        const t = (temp_c - 150) / 200.0;
        return .{ .r = @intFromFloat(255 * t), .g = 255, .b = @intFromFloat(255 * (1 - t)), .a = 255 };
    }
    if (temp_c < 550) {
        const t = (temp_c - 350) / 200.0;
        return .{ .r = 255, .g = @intFromFloat(255 * (1 - t)), .b = 0, .a = 255 };
    }
    const t = @min(1.0, (temp_c - 550) / 250.0);
    return .{ .r = 255, .g = @intFromFloat(120 * (1 - t)), .b = 0, .a = 255 };
}

/// Pad-wear colour by remaining life fraction: red (worn) -> yellow -> green (fresh).
pub fn wearColor(remaining01: f32) rl.Color {
    const r = std.math.clamp(remaining01, 0.0, 1.0);
    if (r < 0.5) {
        const t = r / 0.5;
        return .{ .r = 230, .g = @intFromFloat(60 + 160 * t), .b = 30, .a = 255 };
    }
    const t = (r - 0.5) / 0.5;
    return .{ .r = @intFromFloat(230 + (40 - 230) * t), .g = 210, .b = 40, .a = 255 };
}

pub fn gearColor(gear: i32, rpm_ratio: f32, tick_ms: u32) rl.Color {
    if (gear <= 0) return .{ .r = 255, .g = 40, .b = 40, .a = 255 };
    if (rpm_ratio > 0.95 and (tick_ms / 75) % 2 == 0) return .{ .r = 255, .g = 40, .b = 40, .a = 255 };
    return .{ .r = 245, .g = 245, .b = 245, .a = 255 };
}

pub const muted = rl.Color{ .r = 152, .g = 152, .b = 152, .a = 255 };
pub const label = rl.Color{ .r = 172, .g = 172, .b = 172, .a = 255 };
pub const panel = rl.Color{ .r = 0, .g = 0, .b = 0, .a = 255 };
pub const panel_edge = rl.Color{ .r = 48, .g = 48, .b = 48, .a = 255 };

test "gear encoding" {
    var buf: [8]u8 = undefined;
    try std.testing.expectEqualStrings("R", gearString(&buf, 0));
    try std.testing.expectEqualStrings("N", gearString(&buf, 1));
    try std.testing.expectEqualStrings("1", gearString(&buf, 2));
    try std.testing.expectEqualStrings("6", gearString(&buf, 7));
}
