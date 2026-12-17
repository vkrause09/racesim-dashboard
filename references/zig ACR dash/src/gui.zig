const std = @import("std");
const rl = @import("raylib");
const ac = @import("ac.zig");
const display = @import("display.zig");
const units = @import("units.zig");

pub const Screen = struct {
    width: i32 = 1024,
    height: i32 = 600,
};

/// Layout (1024x600, all black):
///   top/bottom : RPM gradient strips
///   left column: tyre diagram (2x2, brake-temp + pad-wear mini bars),
///                TC / ABS lamps, stage time
///   centre     : huge gear with shift flash, T/B/C bars underneath
///   right col  : speed (XL), RPM, stage progress %
pub const Gui = struct {
    screen: Screen,
    font_path: [:0]const u8,
    font_gear: rl.Font,
    font_xl: rl.Font,
    font_lg: rl.Font,
    font_md: rl.Font,
    font_smed: rl.Font,
    font_sm: rl.Font,
    loaded_custom: bool,
    session_hash: u64 = 0,
    pad_max: [4]f32 = .{ 0, 0, 0, 0 }, // per-wheel pad-life session max (self-calibration)

    // own stage clock, used when the game reports no current time
    stage_clock_s: f32 = 0,
    last_tick_s: f32 = 0,
    clock_started: bool = false,
    last_clock_distance: f32 = 0,

    pub fn init(screen: Screen, font_path: [:0]const u8, monitor: ?i32) !Gui {
        rl.setConfigFlags(.{ .window_undecorated = false });
        rl.initWindow(screen.width, screen.height, "ACR Dashboard");
        rl.setTargetFPS(60);

        const mon_count = rl.getMonitorCount();
        if (mon_count > 1) {
            var target_mon: i32 = monitor orelse blk: {
                // Default: the monitor below the main one (largest Y),
                // matching the FH6 dash placement on the USB-C screen.
                var best_y: f32 = -999999;
                var found: i32 = 0;
                var i: i32 = 0;
                while (i < mon_count) : (i += 1) {
                    const pos = rl.getMonitorPosition(i);
                    if (pos.y > best_y) {
                        best_y = pos.y;
                        found = i;
                    }
                }
                break :blk found;
            };
            if (target_mon < 0) target_mon = 0;
            if (target_mon >= mon_count) target_mon = mon_count - 1;
            rl.setWindowMonitor(target_mon);
        }

        const default_font = try rl.getFontDefault();
        var gui: Gui = .{
            .screen = screen,
            .font_path = font_path,
            .font_gear = default_font,
            .font_xl = default_font,
            .font_lg = default_font,
            .font_md = default_font,
            .font_smed = default_font,
            .font_sm = default_font,
            .loaded_custom = false,
        };

        if (rl.fileExists(font_path)) {
            gui.font_gear = rl.loadFontEx(font_path, 350, null) catch default_font;
            gui.font_xl = rl.loadFontEx(font_path, 120, null) catch default_font;
            gui.font_lg = rl.loadFontEx(font_path, 72, null) catch default_font;
            gui.font_md = rl.loadFontEx(font_path, 55, null) catch default_font;
            gui.font_smed = rl.loadFontEx(font_path, 45, null) catch default_font;
            gui.font_sm = rl.loadFontEx(font_path, 20, null) catch default_font;
            gui.loaded_custom = true;
        }

        return gui;
    }

    pub fn deinit(self: *Gui) void {
        if (self.loaded_custom) {
            rl.unloadFont(self.font_gear);
            rl.unloadFont(self.font_xl);
            rl.unloadFont(self.font_lg);
            rl.unloadFont(self.font_md);
            rl.unloadFont(self.font_smed);
            rl.unloadFont(self.font_sm);
        }
        rl.closeWindow();
    }

    pub fn shouldClose(self: *const Gui) bool {
        _ = self;
        return rl.windowShouldClose();
    }

    fn stageTime(self: *Gui, t: ac.Telemetry, now_s: f32) f32 {
        if (!t.connected) {
            // No live telemetry: hold the clock at zero (waiting screen).
            self.clock_started = false;
            self.stage_clock_s = 0;
            self.last_tick_s = now_s;
            return 0;
        }
        // Prefer the game's own stage clock when it reports one.
        if (t.i_current_time_ms > 0) {
            self.stage_clock_s = @as(f32, @floatFromInt(t.i_current_time_ms)) / 1000.0;
            self.last_tick_s = now_s;
            self.clock_started = true;
            self.last_clock_distance = t.distance_traveled;
            return self.stage_clock_s;
        }
        if (!self.clock_started) {
            self.last_tick_s = now_s;
            self.clock_started = true;
            return 0;
        }
        const dt = std.math.clamp(now_s - self.last_tick_s, 0.0, 0.5);
        self.last_tick_s = now_s;
        // Restarted the stage: distance rewound, so restart our clock.
        if (t.distance_traveled < self.last_clock_distance - 50.0 and self.last_clock_distance > 500.0) {
            self.stage_clock_s = 0;
        }
        self.last_clock_distance = t.distance_traveled;
        // Only run our clock while actually moving in a live session.
        // (ACR does not reliably publish a LIVE status, so gate on
        // connection + motion instead.)
        if (t.connected and (t.distance_traveled > 0 or t.speed_kmh > 0.5)) {
            self.stage_clock_s += dt;
        }
        return self.stage_clock_s;
    }

    pub fn draw(self: *Gui, t: ac.Telemetry, unit_mode: units.Units) void {
        const w = self.screen.width;
        const h = self.screen.height;
        const tick_s: f32 = @floatCast(rl.getTime());
        const tick = tick_s * 1000;

        // Car/track changed (or first static data): restart clock-based state.
        if (t.session_hash != 0 and t.session_hash != self.session_hash) {
            self.session_hash = t.session_hash;
            self.pad_max = .{ 0, 0, 0, 0 };
            self.stage_clock_s = 0;
            self.clock_started = false;
        }

        const stage_s = self.stageTime(t, tick_s);
        // ACR leaves iCurrentTime at 0 on stages; its currentTime string
        // carries the stage clock. Fall back to our own clock last.
        const cur_s: f32 = if (t.i_current_time_ms > 0)
            @as(f32, @floatFromInt(t.i_current_time_ms)) / 1000.0
        else if (t.stage_time_str_s > 0)
            t.stage_time_str_s
        else
            stage_s;

        rl.beginDrawing();
        defer rl.endDrawing();
        rl.clearBackground(.{ .r = 0, .g = 0, .b = 0, .a = 255 });

        // zone panels (black on black; only the edges show)
        rl.drawRectangle(0, 80, 250, h - 160, display.panel);
        rl.drawRectangle(250, 80, 2, h - 160, display.panel_edge);
        rl.drawRectangle(w - 250, 80, 250, h - 160, display.panel);
        rl.drawRectangle(w - 250, 80, 2, h - 160, display.panel_edge);

        //rpm gradient strips - top and bottom
        const rpm_r = display.rpmRatio(t.rpm, t.max_rpm);
        drawTach(w, h, rpm_r);

        // ----- left column -----
        drawTyres(self, t, unit_mode, @intFromFloat(tick));

        // TC / ABS lamps: black = off, steady colour = enabled,
        // flashing colour = intervening right now.
        drawLamp(self, 14, 306, 108, 72, "TC", .{ .r = 255, .g = 140, .b = 0, .a = 255 }, t.tc_enabled, t.tc_active, @intFromFloat(tick));
        drawLamp(self, 128, 306, 108, 72, "ABS", .{ .r = 230, .g = 32, .b = 32, .a = 255 }, t.abs_enabled, t.abs_active, @intFromFloat(tick));

        // stage time (since stage start)
        var cur_buf: [16]u8 = undefined;
        const cur_txt = display.formatLapTime(cur_s, &cur_buf);
        drawLabel(self, 14, 396, "STAGE TIME", self.font_sm, display.label);
        drawLabel(self, 14, 418, cur_txt, self.font_md, .white);

        // ----- centre: gear + shift flash -----
        {
            var gear_zbuf: [16]u8 = undefined;
            var gear_buf: [8]u8 = undefined;
            const gear_str = display.gearString(&gear_buf, t.gear);
            // Shift flash: the whole centre interior panel fills solid
            // #ff0000 and the gear inverts to black on it; between
            // flashes the panel is black and the gear is white.
            const tick_ms: u32 = @intFromFloat(tick);
            const shift_flash = rpm_r > 0.9 and (tick_ms / 80) % 2 == 0;
            const gear_col: rl.Color = if (shift_flash) .black else display.gearColor(t.gear, rpm_r, tick_ms);
            @memcpy(gear_zbuf[0..gear_str.len], gear_str);
            gear_zbuf[gear_str.len] = 0;
            const gear_size = rl.measureTextEx(
                self.font_gear,
                gear_zbuf[0..gear_str.len :0],
                @floatFromInt(self.font_gear.baseSize),
                1,
            );
            const gear_x: i32 = @divTrunc(w, 2) - @as(i32, @intFromFloat(gear_size.x * 0.5));
            const gear_y: i32 = 135;

            if (shift_flash) {
                // centre interior: x 252..772, y 80..452 (above the T/B/C bars)
                rl.drawRectangle(252, 80, 520, 372, .{ .r = 255, .g = 0, .b = 0, .a = 255 });
            }

            drawTextZ(self.font_gear, gear_str, gear_x, gear_y, gear_col);
        }

        // ----- centre-bottom: pedal/clutch input bars (horizontal) -----
        drawInputBars(self, t.throttle, t.brake, t.clutch);

        // ----- right column: speed / RPM / stage progress -----
        const speed = units.speed(t, unit_mode);
        drawLabel(self, 788, 96, units.speedLabel(unit_mode), self.font_sm, display.muted);
        drawValueBlock(self, 788, 118, "{d}", .{@as(i32, @intFromFloat(speed))}, self.font_xl, .white);

        rl.drawRectangle(774, 245, 250, 1, display.panel_edge);

        drawLabel(self, 788, 258, "RPM", self.font_sm, display.muted);
        drawValueBlock(self, 788, 280, "{d}", .{@as(i32, @intFromFloat(t.rpm))}, self.font_lg, .white);

        rl.drawRectangle(774, 375, 250, 1, display.panel_edge);

        var prog_buf: [16]u8 = undefined;
        const prog_txt = if (t.track_spline_length > 0)
            std.fmt.bufPrint(&prog_buf, "{d:.0}%", .{t.progress * 100.0}) catch "?"
        else
            std.fmt.bufPrint(&prog_buf, "{d:.1}", .{t.distance_traveled / 1000.0}) catch "?";
        drawLabel(self, 788, 388, "STAGE", self.font_sm, display.muted);
        drawValueBlock(self, 788, 410, "{s}", .{prog_txt}, self.font_lg, .white);

        if (!t.connected) {
            drawLabel(self, 190, 530, "WAITING FOR TELEMETRY", self.font_md, display.muted);
        }

        drawLabel(self, 14, 488, "v1.0.0 VK Racing", self.font_sm, display.muted);
    }
};

fn drawTach(width: i32, height: i32, rpm_ratio: f32) void {
    const tach_h: i32 = 80;
    const ty_bottom: i32 = height - tach_h;
    const black = rl.Color{ .r = 0, .g = 0, .b = 0, .a = 255 };
    const edge = rl.Color{ .r = 165, .g = 165, .b = 165, .a = 140 };
    // strip backgrounds + inner accent lines (both strips 80px, symmetric)
    rl.drawRectangle(0, ty_bottom, width, tach_h, black);
    rl.drawRectangle(0, ty_bottom, width, 3, edge);
    rl.drawRectangle(0, 0, width, tach_h, black);
    rl.drawRectangle(0, tach_h - 3, width, 3, edge);

    // Gradient fill in 4px segments drawn 5px wide (1px overlap) so the
    // gradient is continuous even under display scaling. Colour is fixed
    // by position along the strip, fill stops at rpm_ratio.
    const fill_w: i32 = @intFromFloat(@as(f32, @floatFromInt(width)) * rpm_ratio);
    var x: i32 = 0;
    while (x < fill_w) : (x += 4) {
        const seg_w = @min(5, fill_w - x);
        const ratio = @as(f32, @floatFromInt(x + 2)) / @as(f32, @floatFromInt(width));
        const col = display.rpmColor(ratio);
        rl.drawRectangle(x, ty_bottom + 3, seg_w, tach_h - 3, col);
        rl.drawRectangle(x, 0, seg_w, tach_h - 3, col);
    }
}

/// Warning lamp: black = system off, steady colour = enabled,
/// flashing colour = intervening right now.
fn drawLamp(gui: *Gui, x: i32, y: i32, w: i32, h: i32, label: []const u8, on_color: rl.Color, enabled: bool, active: bool, tick_ms: u32) void {
    const dark_on = rl.Color{
        .r = @intFromFloat(@as(f32, @floatFromInt(on_color.r)) * 0.32),
        .g = @intFromFloat(@as(f32, @floatFromInt(on_color.g)) * 0.32),
        .b = @intFromFloat(@as(f32, @floatFromInt(on_color.b)) * 0.32),
        .a = 255,
    };
    const flashing_on = active and (tick_ms / 140) % 2 == 0;
    const fill: rl.Color = if (!enabled and !active)
        .{ .r = 0, .g = 0, .b = 0, .a = 255 }
    else if (active)
        (if (flashing_on) on_color else dark_on)
    else
        on_color;
    const txt_col: rl.Color = if (active and !flashing_on)
        .{ .r = 225, .g = 225, .b = 225, .a = 255 }
    else if (enabled or active)
        .black
    else
        .{ .r = 105, .g = 105, .b = 105, .a = 255 };

    rl.drawRectangle(x, y, w, h, fill);
    rl.drawRectangleLinesEx(rl.Rectangle.init(@floatFromInt(x), @floatFromInt(y), @floatFromInt(w), @floatFromInt(h)), 2, display.panel_edge);

    const tw = measureTextZ(gui.font_smed, label);
    const th: f32 = @floatFromInt(gui.font_smed.baseSize);
    drawTextZ(
        gui.font_smed,
        label,
        x + @divTrunc(w, 2) - @as(i32, @intFromFloat(tw * 0.5)),
        y + @divTrunc(h, 2) - @as(i32, @intFromFloat(th * 0.5)),
        txt_col,
    );
}

fn drawTyres(gui: *Gui, t: ac.Telemetry, unit_mode: units.Units, tick_ms: u32) void {
    const labels = [_][]const u8{ "FL", "FR", "RL", "RR" };
    const tw: i32 = 108;
    const th: i32 = 88;
    const gap: i32 = 12;
    const x0: i32 = 14;
    const y0: i32 = 96;

    for (t.tyre_temp_c, 0..) |tc, i| {
        const col: i32 = @intCast(i % 2);
        const row: i32 = @intCast(i / 2);
        const x = x0 + col * (tw + gap);
        const y = y0 + row * (th + gap);
        const psi = units.pressurePsi(t.tyre_pressure[i]);
        // A wheel at 0 PSI (in a live session) flashes red.
        const flat = t.connected and psi < 0.5;
        var bg = display.tyreTempColor(tc);
        if (flat and (tick_ms / 150) % 2 == 0) {
            bg = .{ .r = 255, .g = 0, .b = 0, .a = 255 };
        }
        rl.drawRectangle(x, y, tw, th, bg);
        rl.drawRectangleLinesEx(rl.Rectangle.init(@floatFromInt(x), @floatFromInt(y), @floatFromInt(tw), @floatFromInt(th)), 2, .black);

        drawLabel(gui, x + 8, y + 6, labels[i], gui.font_sm, .black);

        // PSI readout, top-right (placeholder while no telemetry).
        var psi_buf: [16]u8 = undefined;
        const psi_txt = if (t.connected)
            std.fmt.bufPrint(&psi_buf, "{d:.0} PSI", .{psi}) catch "?"
        else
            "-- PSI";
        const psi_w = measureTextZ(gui.font_sm, psi_txt);
        drawLabel(gui, x + tw - @as(i32, @intFromFloat(psi_w)) - 8, y + 6, psi_txt, gui.font_sm, .black);
        var buf: [8]u8 = undefined;
        const temp_txt = std.fmt.bufPrint(&buf, "{d:.0}{s}", .{ units.tempDisplay(tc, unit_mode), units.tempLabel(unit_mode) }) catch "?";
        const tw_txt = measureTextZ(gui.font_sm, temp_txt);
        // number sits above the mini bars
        drawLabel(gui, x + tw - @as(i32, @intFromFloat(tw_txt)) - 8, y + th - 52, temp_txt, gui.font_sm, .black);

        // Mini bar 1 (upper): this corner's brake temperature.
        const brake_c = t.brake_temp_c[i];
        const brake_r = display.getRatio(brake_c, 800.0);
        drawMiniBar(x + 6, y + th - 24, tw - 12, 8, brake_r, display.brakeTempColor(brake_c));

        // Mini bar 2 (lower): brake pad wear. ACR publishes pad life at
        // an unknown scale, so self-calibrate against the session max
        // seen for this wheel (bar starts full, shrinks as pads wear).
        if (t.pad_life[i] > gui.pad_max[i]) gui.pad_max[i] = t.pad_life[i];
        const wear_r = display.getRatio(t.pad_life[i], gui.pad_max[i]);
        drawMiniBar(x + 6, y + th - 13, tw - 12, 7, wear_r, display.wearColor(wear_r));
    }
}

fn drawMiniBar(x: i32, y: i32, w: i32, h: i32, ratio: f32, color: rl.Color) void {
    rl.drawRectangle(x, y, w, h, .{ .r = 22, .g = 22, .b = 22, .a = 200 });
    const filled: i32 = @intFromFloat(@round(std.math.clamp(ratio, 0.0, 1.0) * @as(f32, @floatFromInt(w))));
    if (filled > 0) rl.drawRectangle(x, y, filled, h, color);
}

/// Horizontal input bars centred under the gear (keeps both sides of
/// the gear equidistant from the neighbouring columns).
fn drawInputBars(gui: *Gui, throttle: f32, brake: f32, clutch: f32) void {
    drawHorizontalBar(gui, 303, 452, 380, 16, "T", throttle, .{ .r = 19, .g = 186, .b = 13, .a = 255 });
    drawHorizontalBar(gui, 303, 474, 380, 16, "B", brake, .{ .r = 255, .g = 3, .b = 3, .a = 255 });
    drawHorizontalBar(gui, 303, 496, 380, 16, "C", clutch, .{ .r = 145, .g = 145, .b = 145, .a = 255 });
}

fn drawHorizontalBar(gui: *Gui, label_x: i32, y: i32, w: i32, h: i32, label: []const u8, value01: f32, color: rl.Color) void {
    drawLabel(gui, label_x, y - 3, label, gui.font_sm, display.muted);
    const x = label_x + 32;
    const v = std.math.clamp(value01, 0, 1);
    rl.drawRectangle(x, y, w, h, .{ .r = 32, .g = 32, .b = 32, .a = 255 });
    const filled: i32 = @intFromFloat(@round(v * @as(f32, @floatFromInt(w))));
    if (filled > 0) rl.drawRectangle(x, y, filled, h, color);
    rl.drawRectangleLinesEx(rl.Rectangle.init(@floatFromInt(x), @floatFromInt(y), @floatFromInt(w), @floatFromInt(h)), 1, display.panel_edge);
}

fn toZ(buf: []u8, text: []const u8) [:0]const u8 {
    @memcpy(buf[0..text.len], text);
    buf[text.len] = 0;
    return buf[0..text.len :0];
}

fn measureTextZ(font: rl.Font, text: []const u8) f32 {
    var buf: [128]u8 = undefined;
    if (text.len >= buf.len) return 0;
    return rl.measureTextEx(font, toZ(&buf, text), @floatFromInt(font.baseSize), 1).x;
}

fn drawTextZ(font: rl.Font, text: []const u8, x: i32, y: i32, color: rl.Color) void {
    var buf: [128]u8 = undefined;
    if (text.len >= buf.len) return;
    rl.drawTextEx(
        font,
        toZ(&buf, text),
        rl.Vector2.init(@floatFromInt(x), @floatFromInt(y)),
        @floatFromInt(font.baseSize),
        1,
        color,
    );
}

fn drawValueBlock(_: *Gui, x: i32, y: i32, comptime fmt: []const u8, args: anytype, font: rl.Font, color: rl.Color) void {
    var buf: [32]u8 = undefined;
    const txt = std.fmt.bufPrint(&buf, fmt, args) catch "?";
    drawTextZ(font, txt, x, y, color);
}

fn drawLabel(_: *Gui, x: i32, y: i32, text: []const u8, font: rl.Font, color: rl.Color) void {
    drawTextZ(font, text, x, y, color);
}
