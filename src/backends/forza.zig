//! Forza Horizon "Data Out" UDP backend (324-byte packets, little endian).

const std = @import("std");
const tel = @import("../telemetry.zig");

pub const default_port: u16 = 20067;
pub const packet_size = 324;

fn readIntLe(comptime T: type, bytes: []const u8, off: *usize) !T {
    const n = @sizeOf(T);
    if (off.* + n > bytes.len) return error.PacketTooShort;
    const v = std.mem.readInt(T, bytes[off.*..][0..n], .little);
    off.* += n;
    return v;
}

fn readF32Le(bytes: []const u8, off: *usize) !f32 {
    const raw = try readIntLe(u32, bytes, off);
    return @bitCast(raw);
}

pub const Packet = struct {
    is_race_on: i32,
    timestamp_ms: u32,

    engine_max_rpm: f32,
    engine_idle_rpm: f32,
    current_engine_rpm: f32,

    acceleration_x: f32,
    acceleration_y: f32,
    acceleration_z: f32,

    velocity_x: f32,
    velocity_y: f32,
    velocity_z: f32,

    angular_velocity_x: f32,
    angular_velocity_y: f32,
    angular_velocity_z: f32,

    yaw: f32,
    pitch: f32,
    roll: f32,

    norm_susp_travel_fl: f32,
    norm_susp_travel_fr: f32,
    norm_susp_travel_rl: f32,
    norm_susp_travel_rr: f32,

    tire_slip_ratio_fl: f32,
    tire_slip_ratio_fr: f32,
    tire_slip_ratio_rl: f32,
    tire_slip_ratio_rr: f32,

    wheel_rot_speed_fl: f32,
    wheel_rot_speed_fr: f32,
    wheel_rot_speed_rl: f32,
    wheel_rot_speed_rr: f32,

    wheel_on_rumble_fl: i32,
    wheel_on_rumble_fr: i32,
    wheel_on_rumble_rl: i32,
    wheel_on_rumble_rr: i32,

    wheel_in_puddle_fl: f32,
    wheel_in_puddle_fr: f32,
    wheel_in_puddle_rl: f32,
    wheel_in_puddle_rr: f32,

    surface_rumble_fl: f32,
    surface_rumble_fr: f32,
    surface_rumble_rl: f32,
    surface_rumble_rr: f32,

    tire_slip_angle_fl: f32,
    tire_slip_angle_fr: f32,
    tire_slip_angle_rl: f32,
    tire_slip_angle_rr: f32,

    tire_combined_slip_fl: f32,
    tire_combined_slip_fr: f32,
    tire_combined_slip_rl: f32,
    tire_combined_slip_rr: f32,

    susp_travel_m_fl: f32,
    susp_travel_m_fr: f32,
    susp_travel_m_rl: f32,
    susp_travel_m_rr: f32,

    car_ordinal: i32,
    car_class: i32,
    car_performance_index: i32,
    drivetrain_type: i32,
    num_cylinders: i32,

    car_group: u32,
    smashable_vel_diff: f32,
    smashable_mass: f32,

    position_x: f32,
    position_y: f32,
    position_z: f32,

    speed_mps: f32,
    power_watts: f32,
    torque_nm: f32,

    tire_temp_fl: f32,
    tire_temp_fr: f32,
    tire_temp_rl: f32,
    tire_temp_rr: f32,

    boost: f32,
    fuel: f32,
    distance_traveled: f32,
    best_lap: f32,
    last_lap: f32,
    current_lap: f32,
    current_race_time: f32,

    lap_number: u16,
    race_position: u8,
    accel: u8,
    brake: u8,
    clutch: u8,
    handbrake: u8,
    gear: u8,
    steer: i8,
    normalized_driving_line: i8,
    normalized_ai_brake_diff: i8,

    pub fn waiting() Packet {
        var p = std.mem.zeroes(Packet);
        p.engine_max_rpm = 9000;
        p.engine_idle_rpm = 800;
        p.gear = 11;
        return p;
    }

    pub fn parse(bytes: []const u8) !Packet {
        if (bytes.len != packet_size) return error.PacketWrongSize;
        var off: usize = 0;

        return .{
            .is_race_on = try readIntLe(i32, bytes, &off),
            .timestamp_ms = try readIntLe(u32, bytes, &off),

            .engine_max_rpm = try readF32Le(bytes, &off),
            .engine_idle_rpm = try readF32Le(bytes, &off),
            .current_engine_rpm = try readF32Le(bytes, &off),

            .acceleration_x = try readF32Le(bytes, &off),
            .acceleration_y = try readF32Le(bytes, &off),
            .acceleration_z = try readF32Le(bytes, &off),

            .velocity_x = try readF32Le(bytes, &off),
            .velocity_y = try readF32Le(bytes, &off),
            .velocity_z = try readF32Le(bytes, &off),

            .angular_velocity_x = try readF32Le(bytes, &off),
            .angular_velocity_y = try readF32Le(bytes, &off),
            .angular_velocity_z = try readF32Le(bytes, &off),

            .yaw = try readF32Le(bytes, &off),
            .pitch = try readF32Le(bytes, &off),
            .roll = try readF32Le(bytes, &off),

            .norm_susp_travel_fl = try readF32Le(bytes, &off),
            .norm_susp_travel_fr = try readF32Le(bytes, &off),
            .norm_susp_travel_rl = try readF32Le(bytes, &off),
            .norm_susp_travel_rr = try readF32Le(bytes, &off),

            .tire_slip_ratio_fl = try readF32Le(bytes, &off),
            .tire_slip_ratio_fr = try readF32Le(bytes, &off),
            .tire_slip_ratio_rl = try readF32Le(bytes, &off),
            .tire_slip_ratio_rr = try readF32Le(bytes, &off),

            .wheel_rot_speed_fl = try readF32Le(bytes, &off),
            .wheel_rot_speed_fr = try readF32Le(bytes, &off),
            .wheel_rot_speed_rl = try readF32Le(bytes, &off),
            .wheel_rot_speed_rr = try readF32Le(bytes, &off),

            .wheel_on_rumble_fl = try readIntLe(i32, bytes, &off),
            .wheel_on_rumble_fr = try readIntLe(i32, bytes, &off),
            .wheel_on_rumble_rl = try readIntLe(i32, bytes, &off),
            .wheel_on_rumble_rr = try readIntLe(i32, bytes, &off),

            .wheel_in_puddle_fl = try readF32Le(bytes, &off),
            .wheel_in_puddle_fr = try readF32Le(bytes, &off),
            .wheel_in_puddle_rl = try readF32Le(bytes, &off),
            .wheel_in_puddle_rr = try readF32Le(bytes, &off),

            .surface_rumble_fl = try readF32Le(bytes, &off),
            .surface_rumble_fr = try readF32Le(bytes, &off),
            .surface_rumble_rl = try readF32Le(bytes, &off),
            .surface_rumble_rr = try readF32Le(bytes, &off),

            .tire_slip_angle_fl = try readF32Le(bytes, &off),
            .tire_slip_angle_fr = try readF32Le(bytes, &off),
            .tire_slip_angle_rl = try readF32Le(bytes, &off),
            .tire_slip_angle_rr = try readF32Le(bytes, &off),

            .tire_combined_slip_fl = try readF32Le(bytes, &off),
            .tire_combined_slip_fr = try readF32Le(bytes, &off),
            .tire_combined_slip_rl = try readF32Le(bytes, &off),
            .tire_combined_slip_rr = try readF32Le(bytes, &off),

            .susp_travel_m_fl = try readF32Le(bytes, &off),
            .susp_travel_m_fr = try readF32Le(bytes, &off),
            .susp_travel_m_rl = try readF32Le(bytes, &off),
            .susp_travel_m_rr = try readF32Le(bytes, &off),

            .car_ordinal = try readIntLe(i32, bytes, &off),
            .car_class = try readIntLe(i32, bytes, &off),
            .car_performance_index = try readIntLe(i32, bytes, &off),
            .drivetrain_type = try readIntLe(i32, bytes, &off),
            .num_cylinders = try readIntLe(i32, bytes, &off),

            .car_group = try readIntLe(u32, bytes, &off),
            .smashable_vel_diff = try readF32Le(bytes, &off),
            .smashable_mass = try readF32Le(bytes, &off),

            .position_x = try readF32Le(bytes, &off),
            .position_y = try readF32Le(bytes, &off),
            .position_z = try readF32Le(bytes, &off),

            .speed_mps = try readF32Le(bytes, &off),
            .power_watts = try readF32Le(bytes, &off),
            .torque_nm = try readF32Le(bytes, &off),

            .tire_temp_fl = try readF32Le(bytes, &off),
            .tire_temp_fr = try readF32Le(bytes, &off),
            .tire_temp_rl = try readF32Le(bytes, &off),
            .tire_temp_rr = try readF32Le(bytes, &off),

            .boost = try readF32Le(bytes, &off),
            .fuel = try readF32Le(bytes, &off),
            .distance_traveled = try readF32Le(bytes, &off),
            .best_lap = try readF32Le(bytes, &off),
            .last_lap = try readF32Le(bytes, &off),
            .current_lap = try readF32Le(bytes, &off),
            .current_race_time = try readF32Le(bytes, &off),

            .lap_number = try readIntLe(u16, bytes, &off),
            .race_position = try readIntLe(u8, bytes, &off),
            .accel = try readIntLe(u8, bytes, &off),
            .brake = try readIntLe(u8, bytes, &off),
            .clutch = try readIntLe(u8, bytes, &off),
            .handbrake = try readIntLe(u8, bytes, &off),
            .gear = try readIntLe(u8, bytes, &off),
            .steer = @bitCast(try readIntLe(u8, bytes, &off)),
            .normalized_driving_line = @bitCast(try readIntLe(u8, bytes, &off)),
            .normalized_ai_brake_diff = @bitCast(try readIntLe(u8, bytes, &off)),
        };
    }

    pub fn speedKmh(self: Packet) f32 {
        return self.speed_mps * 3.6;
    }

    pub fn throttle01(self: Packet) f32 {
        return @as(f32, @floatFromInt(self.accel)) / 255.0;
    }

    pub fn brake01(self: Packet) f32 {
        return @as(f32, @floatFromInt(self.brake)) / 255.0;
    }

    pub fn clutch01(self: Packet) f32 {
        return @as(f32, @floatFromInt(self.clutch)) / 255.0;
    }

    pub fn handbrake01(self: Packet) f32 {
        return @as(f32, @floatFromInt(self.handbrake)) / 255.0;
    }

    /// FH6: 0 = reverse, 1..10 = gears, 11 = neutral.
    pub fn canonicalGear(self: Packet) tel.Gear {
        if (self.gear == 0) return .{ .value = -1, .known = true };
        if (self.gear == 11) return .{ .value = 0, .known = true };
        if (self.gear > 11) return .{};
        return .{ .value = @intCast(self.gear), .known = true };
    }
};

pub const Config = struct {
    host: []const u8 = "127.0.0.1",
    port: u16 = default_port,
    only_racing: bool = false,
};

const Bus = struct {
    io: std.Io,
    mutex: std.Io.Mutex = .init,
    latest: ?Packet = null,
    seq: u64 = 0,
    stopping: bool = false,
    only_racing: bool = false,

    fn update(self: *Bus, pkt: Packet) void {
        if (self.only_racing and pkt.is_race_on == 0) return;
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        self.latest = pkt;
        self.seq +%= 1;
    }

    fn snapshot(self: *Bus) struct { pkt: ?Packet, seq: u64 } {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        return .{ .pkt = self.latest, .seq = self.seq };
    }

    fn stop(self: *Bus) void {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        self.stopping = true;
    }

    fn isStopping(self: *Bus) bool {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        return self.stopping;
    }
};

pub const Backend = struct {
    io: std.Io,
    sock: std.Io.net.Socket,
    bus: Bus,
    thread: ?std.Thread = null,
    cfg: Config,
    last_seq: u64 = 0,
    stale: u32 = 0,
    connected: bool = false,
    frames: u64 = 0,
    delta: LapDelta = .{},

    pub fn init(io: std.Io, cfg: Config) !Backend {
        var addr = try std.Io.net.IpAddress.parse(cfg.host, cfg.port);
        const sock = try addr.bind(io, .{ .mode = .dgram, .protocol = .udp });
        var self: Backend = .{
            .io = io,
            .sock = sock,
            .bus = .{ .io = io, .only_racing = cfg.only_racing },
            .cfg = cfg,
        };
        self.thread = try std.Thread.spawn(.{}, receiveLoop, .{ &self.bus, &self.sock, io });
        return self;
    }

    pub fn deinit(self: *Backend) void {
        self.bus.stop();
        if (self.thread) |t| t.join();
        self.thread = null;
        self.sock.close(self.io);
    }

    pub fn name(self: *const Backend) []const u8 {
        _ = self;
        return "Forza Horizon 6";
    }

    pub fn poll(self: *Backend, out: *tel.Telemetry) void {
        self.frames += 1;
        const snap = self.bus.snapshot();
        if (snap.seq != self.last_seq) {
            self.last_seq = snap.seq;
            self.stale = 0;
            self.connected = true;
        } else {
            self.stale +|= 1;
            if (self.stale > 120) self.connected = false;
        }

        out.* = .{
            .connected = self.connected,
            .stamp_ms = self.frames,
            .source = "Forza Horizon 6",
        };
        const pkt = snap.pkt orelse return;
        out.race_on = pkt.is_race_on != 0;

        out.speed_kmh = pkt.speedKmh();
        out.rpm = pkt.current_engine_rpm;
        out.max_rpm = if (pkt.engine_max_rpm > 0) pkt.engine_max_rpm else 9000;
        out.gear = pkt.canonicalGear();

        out.throttle = pkt.throttle01();
        out.brake = pkt.brake01();
        out.clutch = pkt.clutch01();
        out.handbrake = pkt.handbrake01();
        out.steer = @as(f32, @floatFromInt(pkt.steer)) / 127.0;

        out.fuel_pct = std.math.clamp(pkt.fuel, 0, 1) * 100.0;
        out.power_w = pkt.power_watts;
        out.torque_nm = pkt.torque_nm;
        out.boost_bar = pkt.boost / 14.5038;

        out.tyre_temp_c[0] = fahrenheitToCelsius(pkt.tire_temp_fl);
        out.tyre_temp_c[1] = fahrenheitToCelsius(pkt.tire_temp_fr);
        out.tyre_temp_c[2] = fahrenheitToCelsius(pkt.tire_temp_rl);
        out.tyre_temp_c[3] = fahrenheitToCelsius(pkt.tire_temp_rr);

        out.slip = .{
            pkt.tire_combined_slip_fl,
            pkt.tire_combined_slip_fr,
            pkt.tire_combined_slip_rl,
            pkt.tire_combined_slip_rr,
        };

        out.lap_current_s = if (pkt.current_lap > 0) pkt.current_lap else tel.nan;
        out.lap_last_s = if (pkt.last_lap > 0) pkt.last_lap else tel.nan;
        out.lap_best_s = if (pkt.best_lap > 0) pkt.best_lap else tel.nan;
        out.lap_number = @intCast(pkt.lap_number);
        out.position = @intCast(pkt.race_position);
        out.distance_m = pkt.distance_traveled;

        out.session_key = sessionKey(pkt);

        self.delta.update(pkt.lap_number, pkt.current_lap, pkt.distance_traveled);
        if (self.delta.live_delta) |d| out.delta_s = d;
    }

    /// Latest raw packet, for the probe mode.
    pub fn latestRaw(self: *Backend) ?Packet {
        return self.bus.snapshot().pkt;
    }
};

fn sessionKey(pkt: Packet) u64 {
    var h: u64 = 0xcbf29ce484222325;
    h ^= @as(u64, @intCast(@max(pkt.car_ordinal, 0)));
    h *%= 0x100000001b3;
    h ^= @as(u64, @intCast(@max(pkt.car_class, 0)));
    h *%= 0x100000001b3;
    h ^= @as(u64, @intCast(pkt.car_performance_index & 0xffff));
    return h;
}

fn fahrenheitToCelsius(f: f32) f32 {
    return (f - 32.0) * (5.0 / 9.0);
}

fn receiveLoop(bus: *Bus, sock: *const std.Io.net.Socket, io: std.Io) void {
    var buf: [2048]u8 = undefined;
    while (!bus.isStopping()) {
        const msg = sock.receiveTimeout(io, &buf, .{
            .duration = .{ .raw = .{ .nanoseconds = 1000_000_000 }, .clock = .awake },
        }) catch |err| switch (err) {
            error.Timeout => continue,
            else => break,
        };
        const pkt = Packet.parse(msg.data) catch continue;
        bus.update(pkt);
    }
}

/// Per-lap delta against the best lap seen this session, bucketed by distance.
pub const LapDelta = struct {
    const bucket_m = 10.0;
    const max_buckets = 6000;
    const lap_length_ratio = 1.5;

    best: [max_buckets]f32 = @splat(0),
    best_len: usize = 0,
    best_total: f32 = 0,
    rec: [max_buckets]f32 = @splat(0),
    last_bucket: usize = 0,
    recording_lap: u16 = 0,
    lap_start_dist: f32 = 0,
    initialized: bool = false,
    live_delta: ?f32 = null,

    pub fn update(self: *LapDelta, lap_number: u16, current_lap: f32, distance_traveled: f32) void {
        if (!self.initialized) {
            self.lap_start_dist = distance_traveled;
            self.recording_lap = lap_number;
            self.initialized = true;
            return;
        }

        if (lap_number != self.recording_lap) {
            const rec_len = self.last_bucket + 1;
            const total_time = self.rec[self.last_bucket];
            if (total_time > 0) {
                const best_is_short = self.best_len > 0 and
                    @as(f32, @floatFromInt(rec_len)) > @as(f32, @floatFromInt(self.best_len)) * lap_length_ratio;
                const is_faster = self.best_len == 0 or total_time < self.best_total;
                if (is_faster or best_is_short) {
                    @memcpy(self.best[0..rec_len], self.rec[0..rec_len]);
                    self.best_len = rec_len;
                    self.best_total = total_time;
                }
            }
            self.rec = @splat(0);
            self.last_bucket = 0;
            self.recording_lap = lap_number;
            self.lap_start_dist = distance_traveled;
            self.live_delta = null;
            return;
        }

        if (current_lap <= 0) return;
        const lap_dist = distance_traveled - self.lap_start_dist;
        if (lap_dist < 0) return;
        const bucket = @as(usize, @intFromFloat(lap_dist / bucket_m));
        if (bucket >= max_buckets) return;
        self.rec[bucket] = current_lap;
        if (bucket > self.last_bucket) self.last_bucket = bucket;
        if (self.best_len == 0) {
            self.live_delta = null;
            return;
        }
        const best_is_short = @as(f32, @floatFromInt(self.last_bucket + 1)) >
            @as(f32, @floatFromInt(self.best_len)) * lap_length_ratio;
        if (best_is_short or bucket >= self.best_len) {
            self.live_delta = null;
            return;
        }
        self.live_delta = self.rec[bucket] - self.best[bucket];
    }
};

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

fn buildTestPacket(allocator: std.mem.Allocator) ![]u8 {
    const buf = try allocator.alloc(u8, packet_size);
    @memset(buf, 0);
    var off: usize = 0;
    const Writer = struct {
        fn i32le(b: []u8, o: *usize, v: i32) void {
            std.mem.writeInt(i32, b[o.*..][0..4], v, .little);
            o.* += 4;
        }
        fn u32le(b: []u8, o: *usize, v: u32) void {
            std.mem.writeInt(u32, b[o.*..][0..4], v, .little);
            o.* += 4;
        }
        fn f32le(b: []u8, o: *usize, v: f32) void {
            u32le(b, o, @bitCast(v));
        }
        fn u16le(b: []u8, o: *usize, v: u16) void {
            std.mem.writeInt(u16, b[o.*..][0..2], v, .little);
            o.* += 2;
        }
        fn u8le(b: []u8, o: *usize, v: u8) void {
            b[o.*] = v;
            o.* += 1;
        }
    };

    Writer.i32le(buf, &off, 1); // is_race_on
    Writer.u32le(buf, &off, 1234); // timestamp
    Writer.f32le(buf, &off, 8000); // max rpm
    Writer.f32le(buf, &off, 800); // idle rpm
    Writer.f32le(buf, &off, 4000); // rpm
    // acceleration, velocity, angular velocity
    for (0..9) |_| Writer.f32le(buf, &off, 0);
    // yaw/pitch/roll
    for (0..3) |_| Writer.f32le(buf, &off, 0);
    // susp travel, slip ratio, wheel rot speed
    for (0..12) |_| Writer.f32le(buf, &off, 0);
    // wheel on rumble
    for (0..4) |_| Writer.i32le(buf, &off, 0);
    // puddle, surface rumble, slip angle, combined slip, susp travel m
    for (0..20) |_| Writer.f32le(buf, &off, 0);
    // car ids
    for (0..5) |_| Writer.i32le(buf, &off, 7);
    Writer.u32le(buf, &off, 0); // car group
    Writer.f32le(buf, &off, 0); // smashable vel
    Writer.f32le(buf, &off, 0); // smashable mass
    for (0..3) |_| Writer.f32le(buf, &off, 0); // position
    Writer.f32le(buf, &off, 55.0); // speed m/s
    Writer.f32le(buf, &off, 250000.0); // power
    Writer.f32le(buf, &off, 500.0); // torque
    for (0..4) |_| Writer.f32le(buf, &off, 200.0); // tyre temps F
    Writer.f32le(buf, &off, 20.0); // boost psi
    Writer.f32le(buf, &off, 0.5); // fuel 0..1
    Writer.f32le(buf, &off, 1200.0); // distance
    Writer.f32le(buf, &off, 90.0); // best lap
    Writer.f32le(buf, &off, 91.0); // last lap
    Writer.f32le(buf, &off, 12.5); // current lap
    Writer.f32le(buf, &off, 30.0); // race time
    Writer.u16le(buf, &off, 3); // lap number
    Writer.u8le(buf, &off, 4); // race position
    Writer.u8le(buf, &off, 128); // accel
    Writer.u8le(buf, &off, 64); // brake
    Writer.u8le(buf, &off, 0); // clutch
    Writer.u8le(buf, &off, 0); // handbrake
    Writer.u8le(buf, &off, 5); // gear
    Writer.u8le(buf, &off, @bitCast(@as(i8, -64))); // steer
    Writer.u8le(buf, &off, 0);
    Writer.u8le(buf, &off, 0);

    std.debug.assert(off == packet_size);
    return buf;
}

test "packet size and fields" {
    const gpa = std.testing.allocator;
    const bytes = try buildTestPacket(gpa);
    defer gpa.free(bytes);

    const pkt = try Packet.parse(bytes);
    try std.testing.expectEqual(@as(i32, 1), pkt.is_race_on);
    try std.testing.expectEqual(@as(u32, 1234), pkt.timestamp_ms);
    try std.testing.expectApproxEqAbs(@as(f32, 8000), pkt.engine_max_rpm, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 4000), pkt.current_engine_rpm, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 55), pkt.speed_mps, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 198), pkt.speedKmh(), 0.01);
    try std.testing.expectEqual(@as(u8, 5), pkt.gear);
    try std.testing.expectEqual(@as(u8, 128), pkt.accel);
    try std.testing.expectEqual(@as(i8, -64), pkt.steer);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), pkt.throttle01(), 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.251), pkt.brake01(), 0.002);
    try std.testing.expectEqual(@as(u16, 3), pkt.lap_number);
    try std.testing.expectEqual(@as(u8, 4), pkt.race_position);
}

test "packet rejects wrong size" {
    var small: [323]u8 = @splat(0);
    try std.testing.expectError(error.PacketWrongSize, Packet.parse(&small));
    var big: [325]u8 = @splat(0);
    try std.testing.expectError(error.PacketWrongSize, Packet.parse(&big));
}

test "gear encoding" {
    var p = Packet.waiting();
    p.gear = 0;
    try std.testing.expectEqual(@as(i8, -1), p.canonicalGear().value);
    p.gear = 11;
    try std.testing.expectEqual(@as(i8, 0), p.canonicalGear().value);
    p.gear = 1;
    try std.testing.expectEqual(@as(i8, 1), p.canonicalGear().value);
    p.gear = 10;
    try std.testing.expectEqual(@as(i8, 10), p.canonicalGear().value);
    p.gear = 200;
    try std.testing.expect(!p.canonicalGear().known);
}

test "fahrenheit conversion" {
    try std.testing.expectApproxEqAbs(@as(f32, 100), fahrenheitToCelsius(212), 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 0), fahrenheitToCelsius(32), 0.001);
}
