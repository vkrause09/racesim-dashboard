//! Assetto Corsa / Assetto Corsa Rally shared-memory backend.
//!
//! All titles publish `Local\acpmf_physics`, `Local\acpmf_graphics`, and
//! `Local\acpmf_static`. ACR uses the ACC/Evo layout (800 / 1588 / 820
//! bytes). AC1 uses a strict prefix of the same structs: its physics block
//! ends at `localVelocity` (580 bytes), right before ACR's `p2pActivation`.
//! AC1 publishes temperatures in Celsius, ACR in Kelvin, and AC1 has no
//! `currentMaxRpm`, pad life, or lap delta fields.

const std = @import("std");
const tel = @import("../telemetry.zig");

pub const W = u16; // Windows wchar_t

pub const Variant = enum { auto, ac, acr };

// ---------------------------------------------------------------------------
// Raw layouts (ACC SPageFile*, pack=4). Offsets asserted below.
// ---------------------------------------------------------------------------

pub const Physics = extern struct {
    packet_id: i32,
    gas: f32,
    brake: f32,
    fuel: f32,
    gear: i32,
    rpm: i32,
    steer_angle: f32,
    speed_kmh: f32,
    velocity: [3]f32,
    acc_g: [3]f32,
    wheel_slip: [4]f32,
    wheel_load: [4]f32,
    wheel_pressure: [4]f32,
    wheel_angular_speed: [4]f32,
    tyre_wear: [4]f32,
    tyre_dirty_level: [4]f32,
    tyre_core_temp: [4]f32,
    camber_rad: [4]f32,
    suspension_travel: [4]f32,
    drs: f32,
    tc: f32,
    heading: f32,
    pitch: f32,
    roll: f32,
    cg_height: f32,
    car_damage: [5]f32,
    number_of_tyres_out: i32,
    pit_limiter_on: i32,
    abs: f32,
    kers_charge: f32,
    kers_input: f32,
    autoshifter_on: i32,
    ride_height: [2]f32,
    turbo_boost: f32,
    ballast: f32,
    air_density: f32,
    air_temp: f32,
    road_temp: f32,
    local_angular_vel: [3]f32,
    final_ff: f32,
    performance_meter: f32,
    engine_brake: i32,
    ers_recovery_level: i32,
    ers_power_level: i32,
    ers_heat_charging: i32,
    ers_is_charging: i32,
    kers_current_kj: f32,
    drs_available: i32,
    drs_enabled: i32,
    brake_temp: [4]f32,
    clutch: f32,
    tyre_temp_i: [4]f32,
    tyre_temp_m: [4]f32,
    tyre_temp_o: [4]f32,
    is_ai_controlled: i32,
    tyre_contact_point: [4][3]f32,
    tyre_contact_normal: [4][3]f32,
    tyre_contact_heading: [4][3]f32,
    brake_bias: f32,
    local_velocity: [3]f32,
    // --- end of AC1 physics (580 bytes) ---
    p2p_activation: i32,
    p2p_status: i32,
    current_max_rpm: i32,
    mz: [4]f32,
    fx: [4]f32,
    fy: [4]f32,
    slip_ratio: [4]f32,
    slip_angle: [4]f32,
    tc_in_action: i32,
    abs_in_action: i32,
    suspension_damage: [4]f32,
    tyre_temp: [4]f32,
    water_temp: f32,
    brake_pressure: [4]f32,
    front_brake_compound: i32,
    rear_brake_compound: i32,
    pad_life: [4]f32,
    disc_life: [4]f32,
    ignition_on: i32,
    starter_engine_on: i32,
    is_engine_running: i32,
    kerb_vibration: f32,
    slip_vibrations: f32,
    road_vibrations: f32,
    abs_vibrations: f32,
};

pub const Graphics = extern struct {
    packet_id: i32,
    status: i32,
    session: i32,
    current_time: [15]W,
    last_time: [15]W,
    best_time: [15]W,
    split: [15]W,
    completed_laps: i32,
    position: i32,
    i_current_time: i32,
    i_last_time: i32,
    i_best_time: i32,
    session_time_left: f32,
    distance_traveled: f32,
    is_in_pit: i32,
    current_sector_index: i32,
    last_sector_time: i32,
    number_of_laps: i32,
    tyre_compound: [33]W,
    replay_time_multiplier: f32,
    normalized_car_position: f32,
    active_cars: i32,
    car_coordinates: [60][3]f32,
    car_id: [60]i32,
    player_car_id: i32,
    penalty_time: f32,
    flag: i32,
    penalty: i32,
    ideal_line_on: i32,
    is_in_pit_lane: i32,
    surface_grip: f32,
    mandatory_pit_done: i32,
    wind_speed: f32,
    wind_direction: f32,
    // --- end of AC1 graphics ---
    is_setup_menu_visible: i32,
    main_display_index: i32,
    secondary_display_index: i32,
    tc_level: i32,
    tccut_level: i32,
    engine_map_level: i32,
    abs_level: i32,
    fuel_x_lap: f32,
    rain_lights: i32,
    flashing_lights: i32,
    lights_stage: i32,
    exhaust_temperature: f32,
    wiper_lv: i32,
    driver_stint_total_time_left: i32,
    driver_stint_time_left: i32,
    rain_tyres: i32,
    session_index: i32,
    used_fuel: f32,
    delta_lap_time: [15]W,
    i_delta_lap_time: i32,
    estimated_lap_time: [15]W,
    i_estimated_lap_time: i32,
    is_delta_positive: i32,
    i_split: i32,
    is_valid_lap: i32,
    fuel_estimated_laps: f32,
    track_status: [33]W,
    missing_mandatory_pits: i32,
    clock: f32,
    direction_lights_left: i32,
    direction_lights_right: i32,
    global_yellow: i32,
    global_yellow_1: i32,
    global_yellow_2: i32,
    global_yellow_3: i32,
    global_white: i32,
    global_green: i32,
    global_chequered: i32,
    global_red: i32,
    mfd_tyre_set: i32,
    mfd_fuel_to_add: f32,
    mfd_tyre_pressure_lf: f32,
    mfd_tyre_pressure_rf: f32,
    mfd_tyre_pressure_lr: f32,
    mfd_tyre_pressure_rr: f32,
    track_grip_status: i32,
    rain_intensity: i32,
    rain_intensity_in_10min: i32,
    rain_intensity_in_30min: i32,
    current_tyre_set: i32,
    strategy_tyre_set: i32,
    gap_ahead: i32,
    gap_behind: i32,
};

pub const Static = extern struct {
    sm_version: [15]W,
    ac_version: [15]W,
    number_of_sessions: i32,
    num_cars: i32,
    car_model: [33]W,
    track: [33]W,
    player_name: [33]W,
    player_surname: [33]W,
    player_nick: [33]W,
    sector_count: i32,
    max_torque: f32,
    max_power: f32,
    max_rpm: i32,
    max_fuel: f32,
    suspension_max_travel: [4]f32,
    tyre_radius: [4]f32,
    max_turbo_boost: f32,
    deprecated_1: f32,
    deprecated_2: f32,
    penalties_enabled: i32,
    aid_fuel_rate: f32,
    aid_tire_rate: f32,
    aid_mechanical_damage: f32,
    allow_tyre_blankets: f32,
    aid_stability: f32,
    aid_auto_clutch: i32,
    aid_auto_blip: i32,
    has_drs: i32,
    has_ers: i32,
    has_kers: i32,
    kers_max_j: f32,
    engine_brake_settings_count: i32,
    ers_power_controller_count: i32,
    track_spline_length: f32,
    track_configuration: [33]W,
    ers_max_j: f32,
    is_timed_race: i32,
    has_extra_lap: i32,
    car_skin: [33]W,
    reversed_grid_positions: i32,
    pit_window_start: i32,
    pit_window_end: i32,
    is_online: i32,
    dry_tyres_name: [33]W,
    wet_tyres_name: [33]W,
};

pub const ac1_physics_size = 580;

comptime {
    std.debug.assert(@sizeOf(Physics) == 800);
    std.debug.assert(@sizeOf(Graphics) == 1588);
    std.debug.assert(@sizeOf(Static) == 820);

    std.debug.assert(@offsetOf(Physics, "gear") == 16);
    std.debug.assert(@offsetOf(Physics, "rpm") == 20);
    std.debug.assert(@offsetOf(Physics, "speed_kmh") == 28);
    std.debug.assert(@offsetOf(Physics, "tyre_core_temp") == 152);
    std.debug.assert(@offsetOf(Physics, "turbo_boost") == 276);
    std.debug.assert(@offsetOf(Physics, "brake_temp") == 348);
    std.debug.assert(@offsetOf(Physics, "clutch") == 364);
    // AC1 physics ends here; ACR's extra fields start at this offset.
    std.debug.assert(@offsetOf(Physics, "p2p_activation") == ac1_physics_size);
    std.debug.assert(@offsetOf(Physics, "current_max_rpm") == 588);
    std.debug.assert(@offsetOf(Physics, "water_temp") == 712);

    std.debug.assert(@offsetOf(Graphics, "i_current_time") == 140);
    std.debug.assert(@offsetOf(Graphics, "distance_traveled") == 156);
    std.debug.assert(@offsetOf(Graphics, "normalized_car_position") == 248);
    std.debug.assert(@offsetOf(Graphics, "car_coordinates") == 256);
    std.debug.assert(@offsetOf(Graphics, "i_delta_lap_time") == 1360);

    std.debug.assert(@offsetOf(Static, "car_model") == 68);
    std.debug.assert(@offsetOf(Static, "max_torque") == 404);
    std.debug.assert(@offsetOf(Static, "max_rpm") == 412);
    std.debug.assert(@offsetOf(Static, "max_turbo_boost") == 452);
    std.debug.assert(@offsetOf(Static, "track_spline_length") == 520);
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

pub fn kelvinToC(v: f32) f32 {
    return if (v > 200.0) v - 273.15 else v;
}

fn clamp01(v: f32) f32 {
    return std.math.clamp(v, 0.0, 1.0);
}

pub fn parseWideTime(s: []const W) f32 {
    var idx: usize = 0;
    while (idx < s.len and (s[idx] < '0' or s[idx] > '9')) idx += 1;
    if (idx >= s.len) return 0;

    var first: f32 = 0;
    while (idx < s.len and s[idx] >= '0' and s[idx] <= '9') : (idx += 1) {
        first = first * 10.0 + @as(f32, @floatFromInt(s[idx] - '0'));
    }

    var frac: f32 = 0;
    var place: f32 = 0.1;
    if (idx < s.len and s[idx] == ':') {
        idx += 1;
        var sec: f32 = 0;
        while (idx < s.len and s[idx] >= '0' and s[idx] <= '9') : (idx += 1) {
            sec = sec * 10.0 + @as(f32, @floatFromInt(s[idx] - '0'));
        }
        if (idx < s.len and s[idx] == '.') {
            idx += 1;
            while (idx < s.len and s[idx] >= '0' and s[idx] <= '9') : (idx += 1) {
                frac += @as(f32, @floatFromInt(s[idx] - '0')) * place;
                place /= 10.0;
            }
        }
        return first * 60.0 + sec + frac;
    }
    if (idx < s.len and s[idx] == '.') {
        idx += 1;
        while (idx < s.len and s[idx] >= '0' and s[idx] <= '9') : (idx += 1) {
            frac += @as(f32, @floatFromInt(s[idx] - '0')) * place;
            place /= 10.0;
        }
        return first + frac;
    }
    return first;
}

fn hashWide(h: u64, s: []const W) u64 {
    var x = h;
    for (s) |c| {
        if (c == 0) break;
        x ^= @as(u64, c);
        x *%= 0x100000001b3;
    }
    return x;
}

pub fn wideToUtf8(buf: []u8, wide: []const W) []u8 {
    var n: usize = 0;
    for (wide) |c| {
        if (c == 0) break;
        if (n >= buf.len) break;
        buf[n] = if (c >= 32 and c < 127) @truncate(c) else '?';
        n += 1;
    }
    return buf[0..n];
}

// ---------------------------------------------------------------------------
// Win32 mapping
// ---------------------------------------------------------------------------

extern "kernel32" fn OpenFileMappingW(desired_access: u32, inherit: i32, name: [*:0]const W) ?*anyopaque;
extern "kernel32" fn MapViewOfFile(mapping: ?*anyopaque, access: u32, offset_high: u32, offset_low: u32, num_bytes: usize) ?*anyopaque;
extern "kernel32" fn UnmapViewOfFile(base: ?*const anyopaque) i32;
extern "kernel32" fn CloseHandle(handle: ?*anyopaque) i32;

const FILE_MAP_READ: u32 = 0x0004;
const MAP_SIZE: usize = 4096;

const Mapping = struct {
    handle: ?*anyopaque = null,
    view: ?*anyopaque = null,

    fn open(self: *Mapping, name: [*:0]const W) bool {
        if (self.view != null) return true;
        const h = OpenFileMappingW(FILE_MAP_READ, 0, name) orelse return false;
        // 0 maps the whole section; fall back to a full page if needed.
        const v = MapViewOfFile(h, FILE_MAP_READ, 0, 0, MAP_SIZE) orelse
            MapViewOfFile(h, FILE_MAP_READ, 0, 0, 0) orelse {
            _ = CloseHandle(h);
            return false;
        };
        self.handle = h;
        self.view = v;
        return true;
    }

    fn close(self: *Mapping) void {
        if (self.view) |v| _ = UnmapViewOfFile(v);
        if (self.handle) |h| _ = CloseHandle(h);
        self.handle = null;
        self.view = null;
    }

    fn ptr(self: *const Mapping, comptime T: type) ?*const T {
        const v = self.view orelse return null;
        if (MAP_SIZE < @sizeOf(T)) return null;
        return @ptrCast(@alignCast(v));
    }
};

pub const Config = struct {
    variant: Variant = .auto,
};

pub const Backend = struct {
    allocator: std.mem.Allocator,
    names: [3][:0]W,
    cfg: Config,
    phys: Mapping = .{},
    graph: Mapping = .{},
    stat: Mapping = .{},

    last_graphics_packet: i32 = -1,
    frames_since_packet_change: u32 = 9999,
    frames: u64 = 0,

    st_max_rpm: i32 = 0,
    st_max_power: f32 = 0,
    st_max_torque: f32 = 0,
    st_max_boost: f32 = 0,
    st_max_fuel: f32 = 0,
    st_spline_length: f32 = 0,
    session_hash: u64 = 0,
    variant: Variant = .auto,
    connected: bool = false,

    car_buf: [80]u8 = @splat(0),
    track_buf: [80]u8 = @splat(0),

    pub fn init(allocator: std.mem.Allocator, cfg: Config) !Backend {
        const names: [3][:0]W = .{
            try std.unicode.utf8ToUtf16LeAllocZ(allocator, "Local\\acpmf_physics"),
            try std.unicode.utf8ToUtf16LeAllocZ(allocator, "Local\\acpmf_graphics"),
            try std.unicode.utf8ToUtf16LeAllocZ(allocator, "Local\\acpmf_static"),
        };
        return .{ .allocator = allocator, .names = names, .cfg = cfg, .variant = cfg.variant };
    }

    pub fn deinit(self: *Backend) void {
        self.phys.close();
        self.graph.close();
        self.stat.close();
        for (self.names) |n| self.allocator.free(n);
    }

    pub fn name(self: *const Backend) []const u8 {
        return switch (self.variant) {
            .ac => "Assetto Corsa",
            .acr => "Assetto Corsa Rally",
            .auto => "Assetto Corsa (auto)",
        };
    }

    pub fn rawPhysics(self: *const Backend) ?*const Physics {
        return self.phys.ptr(Physics);
    }
    pub fn rawGraphics(self: *const Backend) ?*const Graphics {
        return self.graph.ptr(Graphics);
    }
    pub fn rawStatic(self: *const Backend) ?*const Static {
        return self.stat.ptr(Static);
    }

    pub fn isOpen(self: *const Backend) bool {
        return self.phys.view != null and self.graph.view != null;
    }

    fn tryOpen(self: *Backend) void {
        _ = self.phys.open(self.names[0]);
        _ = self.graph.open(self.names[1]);
        _ = self.stat.open(self.names[2]);
    }

    fn pollStatic(self: *Backend) void {
        const st = self.stat.ptr(Static) orelse return;
        if (st.max_rpm > 0) self.st_max_rpm = st.max_rpm;
        if (st.max_power > 0) self.st_max_power = st.max_power;
        if (st.max_torque > 0) self.st_max_torque = st.max_torque;
        if (st.max_turbo_boost > 0) self.st_max_boost = st.max_turbo_boost;
        if (st.max_fuel > 0) self.st_max_fuel = st.max_fuel;
        if (st.track_spline_length > 0) self.st_spline_length = st.track_spline_length;

        var h: u64 = 0xcbf29ce484222325;
        h = hashWide(h, &st.car_model);
        h = hashWide(h, &st.track);
        h ^= @as(u64, @intCast(@max(st.max_rpm, 0)));
        h *%= 0x100000001b3;
        if (st.max_rpm > 0 or st.car_model[0] != 0) self.session_hash = h;

        const car = wideToUtf8(&self.car_buf, &st.car_model);
        self.car_buf[car.len] = 0;
        const track = wideToUtf8(&self.track_buf, &st.track);
        self.track_buf[track.len] = 0;
    }

    pub fn poll(self: *Backend, out: *tel.Telemetry) void {
        self.frames += 1;
        const frame: u32 = @truncate(self.frames);

        out.* = .{
            .stamp_ms = self.frames,
            .source = self.name(),
        };

        if (!self.isOpen()) {
            if (frame % 30 == 0) self.tryOpen();
            if (!self.isOpen()) {
                self.connected = false;
                return;
            }
        }
        if (frame % 30 == 0) self.pollStatic();

        const phys_ptr = self.phys.ptr(Physics) orelse return;
        const graph_ptr = self.graph.ptr(Graphics) orelse return;

        var phys_copy: Physics = phys_ptr.*;
        if (phys_ptr.packet_id != phys_copy.packet_id) phys_copy = phys_ptr.*;
        const graph_copy: Graphics = graph_ptr.*;

        if (graph_copy.packet_id != self.last_graphics_packet) {
            self.last_graphics_packet = graph_copy.packet_id;
            self.frames_since_packet_change = 0;
        } else {
            self.frames_since_packet_change +|= 1;
        }
        const advancing = self.frames_since_packet_change < 120;
        self.connected = advancing;
        if (!advancing) return;

        // Variant detection: ACR/ACC expose currentMaxRpm at offset 588,
        // AC1 leaves that area as the end of its 580-byte block.
        var variant = self.cfg.variant;
        if (variant == .auto) {
            const cmr = phys_copy.current_max_rpm;
            variant = if (cmr > 1000 and cmr < 30000) .acr else .ac;
        }
        self.variant = variant;
        const is_acc_layout = variant == .acr;

        out.connected = true;
        out.race_on = true;
        out.source = if (variant == .acr) "Assetto Corsa Rally" else "Assetto Corsa";
        out.session_key = self.session_hash;
        out.car = if (self.car_buf[0] != 0) self.car_buf[0..std.mem.indexOfScalar(u8, &self.car_buf, 0).?] else "";
        out.track = if (self.track_buf[0] != 0) self.track_buf[0..std.mem.indexOfScalar(u8, &self.track_buf, 0).?] else "";

        out.gear = if (phys_copy.gear >= 0 and phys_copy.gear < 20)
            .{ .value = @intCast(phys_copy.gear - 1), .known = true }
        else
            .{};

        out.rpm = @floatFromInt(@max(phys_copy.rpm, 0));
        if (is_acc_layout and phys_copy.current_max_rpm > 1000 and phys_copy.current_max_rpm < 30000) {
            out.max_rpm = @floatFromInt(phys_copy.current_max_rpm);
        } else if (self.st_max_rpm > 0) {
            out.max_rpm = @floatFromInt(self.st_max_rpm);
        } else {
            out.max_rpm = 9000;
        }

        out.speed_kmh = phys_copy.speed_kmh;
        out.throttle = clamp01(phys_copy.gas);
        out.brake = clamp01(phys_copy.brake);
        // AC publishes clutch as 1 = released / 0 = pressed.
        out.clutch = clamp01(1.0 - phys_copy.clutch);
        out.steer = std.math.clamp(phys_copy.steer_angle, -1.0, 1.0);

        out.tc_enabled = phys_copy.tc > 0.001 or (is_acc_layout and graph_copy.tc_level > 0);
        out.abs_enabled = phys_copy.abs > 0.001 or (is_acc_layout and graph_copy.abs_level > 0);
        out.tc_active = if (is_acc_layout) phys_copy.tc_in_action != 0 else null;
        out.abs_active = if (is_acc_layout) phys_copy.abs_in_action != 0 else null;

        out.boost_bar = phys_copy.turbo_boost;
        if (self.st_max_fuel > 0) {
            out.fuel_pct = clamp01(phys_copy.fuel / self.st_max_fuel) * 100.0;
        }
        out.water_temp_c = if (is_acc_layout) kelvinToC(phys_copy.water_temp) else tel.nan;

        for (0..4) |i| {
            out.tyre_temp_c[i] = kelvinToC(phys_copy.tyre_core_temp[i]);
            out.brake_temp_c[i] = kelvinToC(phys_copy.brake_temp[i]);
            out.tyre_pressure_psi[i] = phys_copy.wheel_pressure[i];
            out.slip[i] = phys_copy.wheel_slip[i];
            out.tyre_wear[i] = if (is_acc_layout)
                phys_copy.pad_life[i]
            else
                1.0 - clamp01(phys_copy.tyre_wear[i]);
        }

        out.position = graph_copy.position;
        out.laps_completed = graph_copy.completed_laps;
        out.distance_m = graph_copy.distance_traveled;
        if (self.st_spline_length > 0) {
            out.progress = std.math.clamp(graph_copy.distance_traveled / self.st_spline_length, 0.0, 1.0);
        }

        if (graph_copy.i_current_time > 0) {
            out.lap_current_s = @as(f32, @floatFromInt(graph_copy.i_current_time)) / 1000.0;
        } else {
            const stage_s = parseWideTime(&graph_copy.current_time);
            if (stage_s > 0) out.lap_current_s = stage_s;
        }
        if (graph_copy.i_last_time > 0) out.lap_last_s = @as(f32, @floatFromInt(graph_copy.i_last_time)) / 1000.0;
        if (graph_copy.i_best_time > 0) out.lap_best_s = @as(f32, @floatFromInt(graph_copy.i_best_time)) / 1000.0;

        if (is_acc_layout) {
            const d = graph_copy.i_delta_lap_time;
            if (d != 0 and @abs(d) < 600_000) out.delta_s = @as(f32, @floatFromInt(d)) / 1000.0;
        }
    }
};

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

test "struct sizes" {
    try std.testing.expectEqual(@as(usize, 800), @sizeOf(Physics));
    try std.testing.expectEqual(@as(usize, 1588), @sizeOf(Graphics));
    try std.testing.expectEqual(@as(usize, 820), @sizeOf(Static));
    try std.testing.expectEqual(@as(usize, ac1_physics_size), @offsetOf(Physics, "p2p_activation"));
}

test "kelvin heuristic" {
    try std.testing.expectApproxEqAbs(@as(f32, 90.0), kelvinToC(363.15), 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 90.0), kelvinToC(90.0), 0.01);
}

test "parseWideTime" {
    const a = [_]W{ '1', ':', '2', '3', '.', '4', '5', '6', 0 };
    try std.testing.expectApproxEqAbs(@as(f32, 83.456), parseWideTime(&a), 0.001);
    const c = [_]W{ '4', '5', '.', '5', 0 };
    try std.testing.expectApproxEqAbs(@as(f32, 45.5), parseWideTime(&c), 0.001);
    const d = [_]W{ 0, 0 };
    try std.testing.expectEqual(@as(f32, 0), parseWideTime(&d));
}

test "wideToUtf8" {
    var buf: [32]u8 = undefined;
    const wide = [_]W{ 'a', 'b', 0, 'x' };
    try std.testing.expectEqualStrings("ab", wideToUtf8(&buf, &wide));
}

test "gear mapping" {
    // AC: 0 = reverse, 1 = neutral, 2 = first
    const gear: i32 = 2;
    try std.testing.expectEqual(@as(i8, 1), @as(i8, @intCast(gear - 1)));
}
