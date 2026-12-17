const ac = @import("ac.zig");

pub const Units = enum { metric, imperial };

/// Telemetry speed is already km/h from the game.
pub fn speedKmH(t: ac.Telemetry) f32 {
    return t.speed_kmh;
}

pub fn speed(t: ac.Telemetry, units: Units) f32 {
    return switch (units) {
        .metric => t.speed_kmh,
        .imperial => t.speed_kmh * 0.621371,
    };
}

pub fn speedLabel(units: Units) []const u8 {
    return switch (units) {
        .metric => "KM/H",
        .imperial => "MPH",
    };
}

/// carDamage scale is not proportioned consistently across titles
/// (fraction 0..1 vs percent 0..100). Normalise to a percent 0..100:
/// values <= 1.5 are treated as fractions.
pub fn damagePercent(raw: f32) f32 {
    if (raw <= 0) return 0;
    const pct = if (raw <= 1.5) raw * 100.0 else raw;
    return @min(pct, 100.0);
}

/// Temperatures are stored canonically in Celsius; convert only for
/// display in imperial mode. Colour scales always use Celsius.
pub fn tempDisplay(celsius: f32, units: Units) f32 {
    return switch (units) {
        .metric => celsius,
        .imperial => celsius * 9.0 / 5.0 + 32.0,
    };
}

/// Normalise a raw wheel-pressure value to PSI. ACR/ACC publish psi
/// (~20-35); bar (~1.3-2.4) or kPa (~120-240) readings are converted
/// so the dash always shows psi as labelled.
pub fn pressurePsi(raw: f32) f32 {
    if (raw <= 0) return 0;
    if (raw < 5.0) return raw * 14.5038; // bar -> psi
    if (raw > 80.0) return raw / 6.89476; // kPa -> psi
    return raw;
}

pub fn tempLabel(units: Units) []const u8 {
    return switch (units) {
        .metric => "C",
        .imperial => "F",
    };
}
