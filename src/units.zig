//! Display units. Telemetry is canonical (km/h, °C, PSI, W, Nm, bar);
//! conversion happens only when formatting for the screen.

const std = @import("std");

pub const System = enum {
    metric,
    imperial,

    pub fn fromName(s: []const u8) ?System {
        return std.meta.stringToEnum(System, s);
    }

    pub fn name(self: System) []const u8 {
        return @tagName(self);
    }
};

pub const Units = struct {
    system: System = .imperial,

    pub fn speed(self: Units, kmh: f32) f32 {
        return switch (self.system) {
            .metric => kmh,
            .imperial => kmh * 0.621371,
        };
    }

    pub fn speedLabel(self: Units) []const u8 {
        return switch (self.system) {
            .metric => "KM/H",
            .imperial => "MPH",
        };
    }

    pub fn temp(self: Units, celsius: f32) f32 {
        return switch (self.system) {
            .metric => celsius,
            .imperial => celsius * 9.0 / 5.0 + 32.0,
        };
    }

    pub fn tempLabel(self: Units) []const u8 {
        return switch (self.system) {
            .metric => "C",
            .imperial => "F",
        };
    }

    /// Tyre pressures are always PSI, matching both reference dashboards.
    pub fn pressure(self: Units, psi: f32) f32 {
        _ = self;
        return psi;
    }

    pub fn pressureLabel(self: Units) []const u8 {
        _ = self;
        return "PSI";
    }

    pub fn power(self: Units, watts: f32) f32 {
        return switch (self.system) {
            .metric => watts / 1000.0,
            .imperial => watts / 745.699872,
        };
    }

    pub fn powerLabel(self: Units) []const u8 {
        return switch (self.system) {
            .metric => "kW",
            .imperial => "HP",
        };
    }

    pub fn torque(self: Units, nm: f32) f32 {
        return switch (self.system) {
            .metric => nm,
            .imperial => nm * 0.737562,
        };
    }

    pub fn torqueLabel(self: Units) []const u8 {
        return switch (self.system) {
            .metric => "Nm",
            .imperial => "lb-ft",
        };
    }

    pub fn boost(self: Units, bar: f32) f32 {
        return switch (self.system) {
            .metric => bar,
            .imperial => bar * 14.5038,
        };
    }

    pub fn boostLabel(self: Units) []const u8 {
        return switch (self.system) {
            .metric => "bar",
            .imperial => "PSI",
        };
    }

    pub fn distance(self: Units, meters: f32) f32 {
        return switch (self.system) {
            .metric => meters / 1000.0,
            .imperial => meters / 1609.344,
        };
    }

    pub fn distanceLabel(self: Units) []const u8 {
        return switch (self.system) {
            .metric => "km",
            .imperial => "mi",
        };
    }
};

test "unit conversion" {
    const imp: Units = .{ .system = .imperial };
    const met: Units = .{ .system = .metric };
    try std.testing.expectApproxEqAbs(@as(f32, 62.1371), imp.speed(100), 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 100), met.speed(100), 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 212), imp.temp(100), 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 1.341), imp.power(1000), 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 14.5038), imp.boost(1), 0.001);
    try std.testing.expectEqualStrings("MPH", imp.speedLabel());
    try std.testing.expectEqualStrings("KM/H", met.speedLabel());
}
