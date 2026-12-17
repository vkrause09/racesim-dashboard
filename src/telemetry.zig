//! Canonical telemetry shared by every backend and every dashboard layout.
//!
//! All backends normalise into this struct. Channels a backend cannot provide
//! stay NaN, so widgets can render a placeholder, hide, or show zero.

const std = @import("std");

pub const version = "0.1.0";

pub const nan = std.math.nan(f32);

pub const Corner = enum(u2) {
    fl = 0,
    fr = 1,
    rl = 2,
    rr = 3,

    pub fn label(self: Corner) []const u8 {
        return switch (self) {
            .fl => "FL",
            .fr => "FR",
            .rl => "RL",
            .rr => "RR",
        };
    }

    pub fn fromIndex(i: usize) Corner {
        return @enumFromInt(@as(u2, @truncate(i)));
    }
};

/// Gear in canonical form: -1 reverse, 0 neutral, 1.. forward.
pub const Gear = struct {
    value: i8 = 0,
    known: bool = false,

    pub fn format(self: Gear, buf: []u8) []const u8 {
        if (!self.known) return "-";
        if (self.value < 0) return "R";
        if (self.value == 0) return "N";
        return std.fmt.bufPrint(buf, "{d}", .{self.value}) catch "?";
    }
};

pub const Telemetry = struct {
    connected: bool = false,
    /// Forza reports whether a race is actually live; null when unknown.
    race_on: ?bool = null,
    /// Monotonic milliseconds since backend start; used for stale detection.
    stamp_ms: u64 = 0,
    /// Human readable backend name, e.g. "Forza Horizon 6".
    source: []const u8 = "",
    /// Changes when the car/track/session changes; renderers reset per-session state.
    session_key: u64 = 0,

    speed_kmh: f32 = nan,
    rpm: f32 = nan,
    max_rpm: f32 = nan,
    gear: Gear = .{},

    /// Pedals and steering, 0..1 pressed (steer is -1..1, negative left).
    throttle: f32 = nan,
    brake: f32 = nan,
    clutch: f32 = nan,
    handbrake: f32 = nan,
    steer: f32 = nan,

    tc_enabled: ?bool = null,
    tc_active: ?bool = null,
    abs_enabled: ?bool = null,
    abs_active: ?bool = null,

    fuel_pct: f32 = nan,
    power_w: f32 = nan,
    torque_nm: f32 = nan,
    boost_bar: f32 = nan,
    water_temp_c: f32 = nan,

    tyre_temp_c: [4]f32 = .{ nan, nan, nan, nan },
    tyre_pressure_psi: [4]f32 = .{ nan, nan, nan, nan },
    /// 1 = fresh, 0 = fully worn.
    tyre_wear: [4]f32 = .{ nan, nan, nan, nan },
    brake_temp_c: [4]f32 = .{ nan, nan, nan, nan },
    slip: [4]f32 = .{ nan, nan, nan, nan },

    lap_current_s: f32 = nan,
    lap_last_s: f32 = nan,
    lap_best_s: f32 = nan,
    delta_s: f32 = nan,
    lap_number: i32 = std.math.minInt(i32),
    position: i32 = std.math.minInt(i32),
    laps_completed: i32 = std.math.minInt(i32),
    distance_m: f32 = nan,
    /// 0..1 through the current lap/stage.
    progress: f32 = nan,
    session_time_s: f32 = nan,

    car: []const u8 = "",
    track: []const u8 = "",
    session_type: []const u8 = "",

    pub fn isConnected(self: Telemetry) bool {
        return self.connected;
    }

    pub fn tyreTemp(self: Telemetry, c: Corner) f32 {
        return self.tyre_temp_c[@intFromEnum(c)];
    }

    pub fn pressure(self: Telemetry, c: Corner) f32 {
        return self.tyre_pressure_psi[@intFromEnum(c)];
    }

    pub fn wear(self: Telemetry, c: Corner) f32 {
        return self.tyre_wear[@intFromEnum(c)];
    }

    pub fn brakeTemp(self: Telemetry, c: Corner) f32 {
        return self.brake_temp_c[@intFromEnum(c)];
    }

    pub fn slipRatio(self: Telemetry, c: Corner) f32 {
        return self.slip[@intFromEnum(c)];
    }
};

/// Every value a layout widget can bind to.
pub const Channel = enum {
    none,
    speed,
    rpm,
    max_rpm,
    gear,
    throttle,
    brake,
    clutch,
    handbrake,
    steer,
    tc_enabled,
    tc_active,
    abs_enabled,
    abs_active,
    fuel,
    power,
    torque,
    boost,
    water_temp,
    tyre_temp,
    tyre_pressure,
    tyre_wear,
    brake_temp,
    slip,
    lap_current,
    lap_last,
    lap_best,
    delta,
    lap_number,
    position,
    laps_completed,
    distance,
    progress,
    session_time,

    pub fn name(self: Channel) []const u8 {
        return @tagName(self);
    }

    pub fn fromName(s: []const u8) Channel {
        return std.meta.stringToEnum(Channel, s) orelse .none;
    }

    /// Human readable label for the editor's channel picker.
    pub fn label(self: Channel) []const u8 {
        return switch (self) {
            .none => "— none —",
            .speed => "Speed",
            .rpm => "RPM",
            .max_rpm => "Max RPM",
            .gear => "Gear",
            .throttle => "Throttle",
            .brake => "Brake",
            .clutch => "Clutch",
            .handbrake => "Handbrake",
            .steer => "Steering",
            .tc_enabled => "TC enabled",
            .tc_active => "TC active",
            .abs_enabled => "ABS enabled",
            .abs_active => "ABS active",
            .fuel => "Fuel %",
            .power => "Power",
            .torque => "Torque",
            .boost => "Boost",
            .water_temp => "Water temp",
            .tyre_temp => "Tyre temp",
            .tyre_pressure => "Tyre pressure",
            .tyre_wear => "Tyre wear",
            .brake_temp => "Brake temp",
            .slip => "Slip",
            .lap_current => "Lap time",
            .lap_last => "Last lap",
            .lap_best => "Best lap",
            .delta => "Delta",
            .lap_number => "Lap number",
            .position => "Position",
            .laps_completed => "Laps completed",
            .distance => "Distance",
            .progress => "Progress",
            .session_time => "Session time",
        };
    }

    pub fn isBool(self: Channel) bool {
        return switch (self) {
            .tc_enabled, .tc_active, .abs_enabled, .abs_active => true,
            else => false,
        };
    }

    /// Channels that are per-corner and need a corner selector.
    pub fn isCorner(self: Channel) bool {
        return switch (self) {
            .tyre_temp, .tyre_pressure, .tyre_wear, .brake_temp, .slip => true,
            else => false,
        };
    }

    pub fn isTime(self: Channel) bool {
        return switch (self) {
            .lap_current, .lap_last, .lap_best, .session_time => true,
            else => false,
        };
    }
};

/// Reads a numeric channel. Unavailable values are NaN.
pub fn value(t: Telemetry, ch: Channel, corner: Corner) f32 {
    const ci = @intFromEnum(corner);
    return switch (ch) {
        .none => nan,
        .speed => t.speed_kmh,
        .rpm => t.rpm,
        .max_rpm => t.max_rpm,
        .gear => if (t.gear.known) @floatFromInt(t.gear.value) else nan,
        .throttle => t.throttle,
        .brake => t.brake,
        .clutch => t.clutch,
        .handbrake => t.handbrake,
        .steer => t.steer,
        .tc_enabled => boolValue(t.tc_enabled),
        .tc_active => boolValue(t.tc_active),
        .abs_enabled => boolValue(t.abs_enabled),
        .abs_active => boolValue(t.abs_active),
        .fuel => t.fuel_pct,
        .power => t.power_w,
        .torque => t.torque_nm,
        .boost => t.boost_bar,
        .water_temp => t.water_temp_c,
        .tyre_temp => t.tyre_temp_c[ci],
        .tyre_pressure => t.tyre_pressure_psi[ci],
        .tyre_wear => t.tyre_wear[ci],
        .brake_temp => t.brake_temp_c[ci],
        .slip => t.slip[ci],
        .lap_current => t.lap_current_s,
        .lap_last => t.lap_last_s,
        .lap_best => t.lap_best_s,
        .delta => t.delta_s,
        .lap_number => intValue(t.lap_number),
        .position => intValue(t.position),
        .laps_completed => intValue(t.laps_completed),
        .distance => t.distance_m,
        .progress => t.progress,
        .session_time => t.session_time_s,
    };
}

fn boolValue(v: ?bool) f32 {
    const b = v orelse return nan;
    return if (b) 1.0 else 0.0;
}

fn intValue(v: i32) f32 {
    if (v == std.math.minInt(i32)) return nan;
    return @floatFromInt(v);
}

/// Formats a lap/session time as m:ss.mmm.
pub fn formatTime(seconds: f32, buf: []u8) []const u8 {
    if (!isSet(seconds) or seconds <= 0) return "--:--.---";
    const total_ms: u32 = @intFromFloat(@min(seconds * 1000.0, @as(f32, 359_999_000.0)));
    const minutes = total_ms / 60000;
    const secs = (total_ms / 1000) % 60;
    const millis = total_ms % 1000;
    return std.fmt.bufPrint(buf, "{d}:{d:0>2}.{d:0>3}", .{ minutes, secs, millis }) catch "?";
}

/// Formats a signed delta as +s.mmm / -s.mmm.
pub fn formatDelta(seconds: f32, buf: []u8) []const u8 {
    if (!isSet(seconds)) return "--.---";
    const sign: u8 = if (seconds >= 0) '+' else '-';
    const abs_ms: u32 = @intFromFloat(@min(@abs(seconds) * 1000.0, @as(f32, 999_999.0)));
    const secs = abs_ms / 1000;
    const millis = abs_ms % 1000;
    return std.fmt.bufPrint(buf, "{c}{d}.{d:0>3}", .{ sign, secs, millis }) catch "?";
}

pub fn isSet(v: f32) bool {
    return !std.math.isNan(v);
}

test "gear formatting" {
    var buf: [8]u8 = undefined;
    try std.testing.expectEqualStrings("-", (Gear{}).format(&buf));
    try std.testing.expectEqualStrings("R", (Gear{ .value = -1, .known = true }).format(&buf));
    try std.testing.expectEqualStrings("N", (Gear{ .value = 0, .known = true }).format(&buf));
    try std.testing.expectEqualStrings("4", (Gear{ .value = 4, .known = true }).format(&buf));
}

test "channel parsing round trip" {
    const info = @typeInfo(Channel).@"enum";
    for (info.field_names, info.field_values) |fname, val| {
        const ch: Channel = @enumFromInt(val);
        try std.testing.expectEqual(ch, Channel.fromName(fname));
    }
}

test "time formatting" {
    var buf: [32]u8 = undefined;
    try std.testing.expectEqualStrings("1:23.456", formatTime(83.456, &buf));
    try std.testing.expectEqualStrings("--:--.---", formatTime(nan, &buf));
    try std.testing.expectEqualStrings("+0.123", formatDelta(0.123, &buf));
    try std.testing.expectEqualStrings("-1.500", formatDelta(-1.5, &buf));
    try std.testing.expectEqualStrings("--.---", formatDelta(nan, &buf));
}
