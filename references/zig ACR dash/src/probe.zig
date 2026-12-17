//! Live ACR shared-memory probe: `zig build probe`
//! Run it, enter a stage in ACR, and check the printed fields make sense
//! (gear encoding, currentMaxRpm type, Kelvin temps, boost unit,
//! which graphics timing fields populate). Ctrl+C to stop.

const std = @import("std");
const ac = @import("ac.zig");

extern "kernel32" fn Sleep(ms: u32) void;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();

    var reader = try ac.Reader.init(arena);
    defer reader.deinit();

    var stdout_buffer: [16384]u8 = undefined;
    var stdout_file_writer: std.Io.File.Writer = .init(.stdout(), init.io, &stdout_buffer);
    const out = &stdout_file_writer.interface;

    try out.writeAll("ACR probe - waiting for game (Local\\acpmf_*). Ctrl+C to stop.\n");
    try stdout_file_writer.flush();

    var frame: u32 = 0;
    while (true) : (frame += 1) {
        var t: ac.Telemetry = .{};
        reader.snapshot(&t, frame);

        const rp_opt = reader.rawPhysics();
        const rg_opt = reader.rawGraphics();
        const rs = reader.rawStatic();

        if (!reader.isOpen() or rp_opt == null or rg_opt == null) {
            try out.print("not connected (open={}) - is ACR running and in a stage?\n", .{reader.isOpen()});
            try stdout_file_writer.flush();
            Sleep(500);
            continue;
        }
        const rp = rp_opt.?;
        const rg = rg_opt.?;

        var car_buf: [40]u8 = undefined;
        var track_buf: [40]u8 = undefined;
        var cur_buf: [24]u8 = undefined;
        const car = if (rs) |s| ac.wideToUtf8(&car_buf, &s.car_model) else "";
        const track = if (rs) |s| ac.wideToUtf8(&track_buf, &s.track) else "";
        const cur = ac.wideToUtf8(&cur_buf, &rg.current_time);

        try out.print(
            "pktP={d} pktG={d} status={d} session={d} conn={} | gear={d} rpm={d} curMaxRpm={d} spdKmh={d:.1} gas={d:.2} brk={d:.2} clu={d:.2} steer={d:.2} boost={d:.3} fuel={d:.1}/{d:.1} waterRaw={d:.1}\n",
            .{
                rp.packet_id, rg.packet_id,  rg.status,          rg.session,     t.connected,
                rp.gear,      rp.rpm,        rp.current_max_rpm, rp.speed_kmh,   rp.gas,
                rp.brake,     rp.clutch,     rp.steer_angle,     rp.turbo_boost, rp.fuel,
                t.max_fuel,   rp.water_temp,
            },
        );
        try out.print(
            "  tyreK={d:.0} brakeK={d:.0} press={d:.1} | dist={d:.1} normPos={d:.3} spline={d:.0} prog={d:.2} iCur={d} iLast={d} iBest={d} iDelta={d} pos={d} laps={d} curTime=\"{s}\"\n",
            .{
                rp.tyre_core_temp[0], rp.brake_temp[0],           rp.wheel_pressure[0],
                rg.distance_traveled, rg.normalized_car_position, t.track_spline_length,
                t.progress,           rg.i_current_time,          rg.i_last_time,
                rg.i_best_time,       rg.i_delta_lap_time,        rg.position,
                rg.completed_laps,    cur,
            },
        );
        try out.print(
            "  car=\"{s}\" track=\"{s}\" stMaxRpm={d} stMaxPow={d:.0} stMaxTor={d:.0} stMaxBoost={d:.3}\n",
            .{
                car,                             track,
                if (rs) |s| s.max_rpm else 0,    if (rs) |s| s.max_power else 0,
                if (rs) |s| s.max_torque else 0, if (rs) |s| s.max_turbo_boost else 0,
            },
        );
        try stdout_file_writer.flush();
        Sleep(100);
    }
}
