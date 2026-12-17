//! Animated demo backend, used by the launcher preview, the editor, and
//! `run` with the demo profile. No game or socket required.

const std = @import("std");
const tel = @import("../telemetry.zig");

pub const Backend = struct {
    frames: u64 = 0,
    lap_clock: f32 = 0,
    lap_index: i32 = 1,

    pub fn init() Backend {
        return .{};
    }

    pub fn deinit(self: *Backend) void {
        _ = self;
    }

    pub fn name(self: *const Backend) []const u8 {
        _ = self;
        return "Demo";
    }

    pub fn poll(self: *Backend, out: *tel.Telemetry) void {
        self.frames += 1;
        const t: f32 = @as(f32, @floatFromInt(self.frames)) / 60.0;

        // ~46 s demo lap; loops forever.
        const lap_len: f32 = 46.0;
        self.lap_clock += 1.0 / 60.0;
        if (self.lap_clock >= lap_len) {
            self.lap_clock -= lap_len;
            self.lap_index += 1;
        }
        const lap_frac = self.lap_clock / lap_len;

        // Speed profile: accelerate, cruise, brake zones.
        const speed_wave = 0.5 + 0.5 * @sin(t * 0.55);
        const speed_kmh = std.math.clamp(60.0 + 210.0 * speed_wave + 18.0 * @sin(t * 2.1), 0.0, 300.0);

        const throttle = std.math.clamp(0.15 + 0.85 * speed_wave * speed_wave + 0.1 * @sin(t * 3.3), 0.0, 1.0);
        const brake = std.math.clamp(0.65 * @sin(t * 1.1 + 2.0) * @sin(t * 1.1 + 2.0) - 0.08, 0.0, 1.0);
        const clutch: f32 = if (throttle < 0.2 and brake < 0.1) 0.4 else 0.0;
        const handbrake: f32 = if (@mod(t, 12.0) < 0.8) 1.0 else 0.0; // occasional pull

        // Fake gearbox: 1..6, rpm derived from speed inside the gear.
        const gear_i: i32 = std.math.clamp(@as(i32, @intFromFloat(speed_kmh / 42.0)) + 1, 1, 6);
        const gear_span: f32 = 42.0;
        const gear_low: f32 = @as(f32, @floatFromInt(gear_i - 1)) * gear_span;
        const gear_pos = std.math.clamp((speed_kmh - gear_low) / gear_span, 0.0, 1.0);
        const redline_kick: f32 = if (@mod(t, 6.0) < 0.5) 0.18 else 0.0;
        const max_rpm: f32 = 7600.0;
        const rpm = std.math.clamp(1400.0 + (gear_pos + redline_kick) * (max_rpm - 1400.0), 800.0, max_rpm * 1.01);

        const power_w = throttle * (40_000.0 + 260_000.0 * (rpm / max_rpm));
        const torque_nm = throttle * (160.0 + 280.0 * @sin(std.math.clamp(rpm / max_rpm, 0, 1) * std.math.pi));
        const boost_bar = throttle * 1.4 * (0.4 + 0.6 * @sin(std.math.clamp(rpm / max_rpm, 0, 1) * std.math.pi / 2.0));

        out.* = .{
            .connected = true,
            .race_on = true,
            .stamp_ms = self.frames,
            .source = "Demo",
            .session_key = 0x5eedd3e1,
            .car = "SIMDASH GT",
            .track = "Demo Circuit",
            .session_type = "Practice",

            .speed_kmh = speed_kmh,
            .rpm = rpm,
            .max_rpm = max_rpm,
            .gear = .{ .value = @intCast(gear_i), .known = true },

            .throttle = throttle,
            .brake = brake,
            .clutch = clutch,
            .handbrake = handbrake,
            .steer = 0.75 * @sin(t * 0.9),

            .tc_enabled = true,
            .tc_active = @mod(t, 8.0) < 1.2,
            .abs_enabled = true,
            .abs_active = brake > 0.35,

            .fuel_pct = 64.0 + 4.0 * @sin(t * 0.1),
            .power_w = power_w,
            .torque_nm = torque_nm,
            .boost_bar = boost_bar,
            .water_temp_c = 86.0 + 4.0 * @sin(t * 0.2),

            .tyre_temp_c = .{
                78.0 + 10.0 * @sin(t * 0.32) + brake * 12.0,
                80.0 + 10.0 * @sin(t * 0.32 + 0.4) + brake * 12.0,
                74.0 + 9.0 * @sin(t * 0.28 + 1.1) + throttle * 6.0,
                76.0 + 9.0 * @sin(t * 0.28 + 1.5) + throttle * 6.0,
            },
            .tyre_pressure_psi = .{
                28.4 + 0.4 * @sin(t * 0.5),
                28.6 + 0.4 * @sin(t * 0.5 + 0.3),
                27.9 + 0.3 * @sin(t * 0.45 + 0.9),
                28.1 + 0.3 * @sin(t * 0.45 + 1.2),
            },
            .tyre_wear = .{
                0.92 - 0.06 * lap_frac,
                0.90 - 0.07 * lap_frac,
                0.88 - 0.04 * lap_frac,
                0.89 - 0.05 * lap_frac,
            },
            .brake_temp_c = .{
                180.0 + 340.0 * brake,
                185.0 + 340.0 * brake,
                130.0 + 240.0 * brake,
                135.0 + 240.0 * brake,
            },
            .slip = .{
                0.15 * @sin(t * 1.7),
                0.15 * @sin(t * 1.7 + 0.2),
                0.12 * @sin(t * 1.5 + 0.4),
                0.12 * @sin(t * 1.5 + 0.6),
            },

            .lap_current_s = self.lap_clock,
            .lap_last_s = 93.184,
            .lap_best_s = 92.417,
            .delta_s = 1.6 * @sin(t * 0.45),
            .lap_number = self.lap_index,
            .position = 3,
            .laps_completed = self.lap_index - 1,
            .distance_m = @as(f32, @floatFromInt(self.lap_index - 1)) * 1800.0 + lap_frac * 1800.0,
            .progress = lap_frac,
            .session_time_s = t,
        };
    }
};

test "demo produces connected telemetry" {
    var demo: Backend = .{};
    var t: tel.Telemetry = .{};
    var i: usize = 0;
    while (i < 600) : (i += 1) demo.poll(&t);
    try std.testing.expect(t.connected);
    try std.testing.expect(tel.isSet(t.speed_kmh));
    try std.testing.expect(t.gear.known);
    try std.testing.expect(t.progress >= 0 and t.progress <= 1);
}
