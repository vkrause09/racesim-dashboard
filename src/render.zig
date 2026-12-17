//! Shared widget renderer used by the dashboard runtime, the launcher
//! preview, and the editor canvas.

const std = @import("std");
const rl = @import("raylib");
const layout = @import("layout.zig");
const tel = @import("telemetry.zig");
const units = @import("units.zig");

pub const View = struct {
    rect: rl.Rectangle,
    scale: f32,

    pub fn camera(self: View) rl.Camera2D {
        return .{
            .offset = .{ .x = self.rect.x, .y = self.rect.y },
            .target = .{ .x = 0, .y = 0 },
            .rotation = 0,
            .zoom = self.scale,
        };
    }

    pub fn toBase(self: View, p: rl.Vector2) rl.Vector2 {
        return .{
            .x = (p.x - self.rect.x) / self.scale,
            .y = (p.y - self.rect.y) / self.scale,
        };
    }
};

pub fn computeView(lay: *const layout.Layout, area: rl.Rectangle) View {
    const sx = area.width / lay.width;
    const sy = area.height / lay.height;
    return .{ .rect = area, .scale = switch (lay.scale) {
        .fit => @min(sx, sy),
        .cover => @max(sx, sy),
    } };
}

const FontEntry = struct {
    size: i32,
    font: rl.Font,
    custom: bool,
};

const max_fonts = 32;

const TexEntry = struct {
    path: []u8,
    texture: rl.Texture2D = undefined,
    ok: bool = false,
    retry_at: f64 = 0,
};

pub const Renderer = struct {
    allocator: std.mem.Allocator,
    font_path: [:0]u8,
    data_dir: []u8,
    fonts: [max_fonts]FontEntry = undefined,
    font_count: usize = 0,
    textures: std.ArrayList(TexEntry) = .empty,

    session_key: u64 = 0,
    max_power: f32 = 0,
    max_torque: f32 = 0,
    max_boost: f32 = 0,
    wear_max: [4]f32 = .{ 0, 0, 0, 0 },

    pub fn init(allocator: std.mem.Allocator, font_path: []const u8, data_dir: []const u8) !Renderer {
        const dup = try allocator.dupeSentinel(u8, font_path, 0);
        errdefer allocator.free(dup);
        const data_dup = try allocator.dupe(u8, data_dir);
        return .{ .allocator = allocator, .font_path = dup, .data_dir = data_dup };
    }

    pub fn deinit(self: *Renderer) void {
        for (self.textures.items) |e| {
            if (e.ok) rl.unloadTexture(e.texture);
            self.allocator.free(e.path);
        }
        self.textures.deinit(self.allocator);
        for (self.fonts[0..self.font_count]) |e| {
            if (e.custom) rl.unloadFont(e.font);
        }
        self.font_count = 0;
        self.allocator.free(self.font_path);
        self.allocator.free(self.data_dir);
    }

    pub fn setFontPath(self: *Renderer, font_path: []const u8) !void {
        const dup = try self.allocator.dupeSentinel(u8, font_path, 0);
        for (self.fonts[0..self.font_count]) |e| {
            if (e.custom) rl.unloadFont(e.font);
        }
        self.font_count = 0;
        self.allocator.free(self.font_path);
        self.font_path = dup;
    }

    fn font(self: *Renderer, size_f: f32) rl.Font {
        const size: i32 = @intFromFloat(std.math.clamp(size_f, 6, 400));
        for (self.fonts[0..self.font_count]) |e| {
            if (e.size == size) return e.font;
        }
        var f: rl.Font = rl.getFontDefault() catch return undefined;
        var custom = false;
        if (self.font_path.len > 0) {
            if (rl.loadFontEx(self.font_path, size, null)) |loaded| {
                f = loaded;
                custom = true;
            } else |_| {}
        }
        if (self.font_count < max_fonts) {
            self.fonts[self.font_count] = .{ .size = size, .font = f, .custom = custom };
            self.font_count += 1;
        }
        return f;
    }

    pub fn syncSession(self: *Renderer, t: tel.Telemetry) void {
        if (t.session_key != self.session_key) {
            self.session_key = t.session_key;
            self.max_power = 0;
            self.max_torque = 0;
            self.max_boost = 0;
            self.wear_max = .{ 0, 0, 0, 0 };
        }
    }

    /// Draws the whole layout into `rect` (screen space).
    pub fn draw(self: *Renderer, lay: *const layout.Layout, t: tel.Telemetry, u: units.Units, area: rl.Rectangle, tick_ms: u32) void {
        self.syncSession(t);
        const view = computeView(lay, area);
        const cam = view.camera();
        rl.beginMode2D(cam);
        defer rl.endMode2D();

        for (lay.widgets) |*w| self.drawWidget(w, t, u, tick_ms);
    }

    /// Draws a single widget in base coordinates (used by the editor).
    pub fn drawWidget(self: *Renderer, w: *const layout.Widget, t: tel.Telemetry, u: units.Units, tick_ms: u32) void {
        const uw = u;
        switch (w.kind) {
            .panel => self.drawPanel(w),
            .text => self.drawTextWidget(w, uw),
            .value => self.drawValue(w, t, uw),
            .bar => self.drawBar(w, t, uw),
            .tach => self.drawTach(w, t),
            .tyres => self.drawTyres(w, t, uw, tick_ms),
            .lamp => self.drawLamp(w, t, tick_ms),
            .gear => self.drawGear(w, t, tick_ms),
            .shift_light => self.drawShiftLight(w, t, tick_ms),
            .waiting => self.drawWaiting(w, t),
            .image => self.drawImageWidget(w, t),
        }
    }

    fn drawPanel(self: *Renderer, w: *const layout.Widget) void {
        _ = self;
        const r = widgetRect(w);
        rl.drawRectangleRec(r, color(w.fill));
        if (w.border_width > 0) rl.drawRectangleLinesEx(r, w.border_width, color(w.border));
    }

    fn drawTextWidget(self: *Renderer, w: *const layout.Widget, u: units.Units) void {
        const f = self.font(w.font_size);
        if (w.channel != .none) {
            const txt = channelUnitLabel(w.channel, u, w.unit_override);
            if (txt.len > 0) drawAligned(f, txt, w.x, w.y, w.w, w.@"align", w.font_size, color(w.color));
            return;
        }
        if (w.text.len == 0) return;
        drawAligned(f, w.text, w.x, w.y, w.w, w.@"align", w.font_size, color(w.color));
    }

    fn drawValue(self: *Renderer, w: *const layout.Widget, t: tel.Telemetry, u: units.Units) void {
        const raw = tel.value(t, w.channel, w.corner);
        const f = self.font(w.font_size);
        const r = widgetRect(w);

        // Draw background and border
        const bg = color(w.fill);
        if (bg.a > 0) rl.drawRectangleRec(r, bg);
        if (w.border_width > 0) rl.drawRectangleLinesEx(r, w.border_width, color(w.border));

        if (!tel.isSet(raw)) {
            switch (w.unsupported) {
                .hide => return,
                .zero => {},
                .placeholder => {
                    var buf: [32]u8 = undefined;
                    const txt = if (w.channel.isTime())
                        std.fmt.bufPrint(&buf, "--:--.---", .{}) catch "--"
                    else if (w.channel == .delta)
                        std.fmt.bufPrint(&buf, "--.---", .{}) catch "--"
                    else
                        std.fmt.bufPrint(&buf, "{s}--{s}", .{ w.prefix, w.text }) catch "--";
                    drawAligned(f, txt, w.x, w.y, w.w, w.@"align", w.font_size, color(w.color));
                    return;
                },
            }
        }
        const v = convert(w.channel, raw, u, w.unit_override);
        var buf: [64]u8 = undefined;
        var num: [32]u8 = undefined;
        const digits: []const u8 = if (tel.isSet(raw)) blk: {
            if (w.channel.isTime()) {
                break :blk tel.formatTime(raw, &num);
            }
            if (w.channel == .delta) {
                break :blk tel.formatDelta(raw, &num);
            }
            break :blk fmtNum(&num, v, w.decimals);
        } else if (w.channel.isTime()) blk: {
            break :blk tel.formatTime(0, &num);
        } else if (w.channel == .delta) blk: {
            break :blk tel.formatDelta(tel.nan, &num);
        } else blk: {
            break :blk fmtNum(&num, v, w.decimals);
        };
        const txt = if (w.prefix.len > 0 or w.text.len > 0)
            std.fmt.bufPrint(&buf, "{s}{s}{s}", .{ w.prefix, digits, w.text }) catch digits
        else
            digits;
        drawAligned(f, txt, w.x, w.y, w.w, w.@"align", w.font_size, color(w.color));
    }

    fn drawBar(self: *Renderer, w: *const layout.Widget, t: tel.Telemetry, u: units.Units) void {
        const raw = tel.value(t, w.channel, w.corner);
        const v = if (tel.isSet(raw)) convert(w.channel, raw, u, w.unit_override) else w.min;
        const max = if (w.max > 0) w.max else autoMax(w.channel, t, u, w.unit_override);
        const ratio = if (max > w.min) std.math.clamp((v - w.min) / (max - w.min), 0, 1) else 0;

        const label_w: f32 = if (w.show_label and w.label.len > 0) w.font_size * 1.6 else 0;
        if (w.show_label and w.label.len > 0) {
            const f = self.font(w.font_size);
            drawAligned(f, w.label, w.x, w.y, label_w, .left, w.font_size, color(w.border));
        }

        const track = widgetRect(.{ .x = w.x + label_w, .y = w.y, .w = w.w - label_w, .h = w.h });
        rl.drawRectangleRec(track, color(w.track));
        switch (w.orientation) {
            .horizontal => {
                const filled = track.width * ratio;
                if (filled > 0) rl.drawRectangleRec(.{ .x = track.x, .y = track.y, .width = filled, .height = track.height }, color(w.fill));
            },
            .vertical => {
                const filled = track.height * ratio;
                if (filled > 0) rl.drawRectangleRec(.{ .x = track.x, .y = track.y + track.height - filled, .width = track.width, .height = filled }, color(w.fill));
            },
        }
        if (w.border_width > 0) rl.drawRectangleLinesEx(track, w.border_width, color(w.border));
    }

    fn drawTach(self: *Renderer, w: *const layout.Widget, t: tel.Telemetry) void {
        _ = self;
        const ratio = rpmRatio(t.rpm, t.max_rpm);
        const r = widgetRect(w);

        // Draw background
        rl.drawRectangleRec(r, color(w.track));

        // Draw border if enabled
        if (w.border_width > 0) rl.drawRectangleLinesEx(r, w.border_width, color(w.border));

        // Check if circular tach mode is enabled (using segments field as indicator: 0 = linear, >0 = circular)
        const is_circular = w.segments > 0;

        if (is_circular) {
            self.drawTachCircular(w, t, ratio, r);
        } else {
            self.drawTachLinear(w, t, ratio, r);
        }
    }

    fn drawTachLinear(self: *Renderer, w: *const layout.Widget, t: tel.Telemetry, ratio: f32, r: rl.Rectangle) void {
        _ = t;
        const edge_h: f32 = 3;
        const top = w.edge == .bottom;
        const fill_start = if (top) r.y + w.gap else r.y + edge_h;
        const fill_end = if (top) r.y + r.height - edge_h else r.y + r.height - w.gap;
        const fill_h = @max(0, fill_end - fill_start);

        // edge line on the inner side
        if (top) {
            rl.drawRectangleRec(.{ .x = r.x, .y = r.y + r.height - edge_h, .width = r.width, .height = edge_h }, color(w.border));
        } else {
            rl.drawRectangleRec(.{ .x = r.x, .y = r.y, .width = r.width, .height = edge_h }, color(w.border));
        }

        const seg: f32 = if (w.segments > 0) @floatFromInt(w.segments) else 4;
        const filled_w = r.width * ratio;
        var x: f32 = 0;
        while (x < filled_w) : (x += seg) {
            const sw = @min(seg + 1, filled_w - x);
            const cr = (x + seg * 0.5) / r.width;
            rl.drawRectangleRec(.{ .x = r.x + x, .y = fill_start, .width = sw, .height = fill_h }, rpmColor(cr));
        }
    }

    fn drawTachCircular(self: *Renderer, w: *const layout.Widget, t: tel.Telemetry, ratio: f32, r: rl.Rectangle) void {
        _ = t;
        const cx = r.x + r.width * 0.5;
        const cy = r.y + r.height * 0.5;
        const radius = @min(r.width, r.height) * 0.5 - 4.0;
        const thickness = @max(2.0, w.border_width > 0 ? w.border_width : 8.0);
        const start_angle = w.text_offset_y; // reuse text_offset_y as start angle in degrees
        const sweep_angle = if (w.gap > 0) w.gap else 270.0; // reuse gap as sweep angle

        // Draw background arc
        const track_color = color(w.track);
        const segments = @max(16, @intFromFloat(sweep_angle / 2.0));
        var prev_angle = start_angle;
        for (0..segments) |i| {
            const angle = start_angle + (sweep_angle * @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(segments)));
            const a1 = prev_angle * std.math.pi / 180.0;
            const a2 = angle * std.math.pi / 180.0;
            const x1 = cx + radius * std.math.cos(a1);
            const y1 = cy + radius * std.math.sin(a1);
            const x2 = cx + radius * std.math.cos(a2);
            const y2 = cy + radius * std.math.sin(a2);
            rl.drawLineEx(.{ .x = x1, .y = y1 }, .{ .x = x2, .y = y2 }, thickness, track_color);
            prev_angle = angle;
        }

        // Draw filled arc based on RPM ratio
        const filled_sweep = sweep_angle * ratio;
        const filled_segments = @max(8, @intFromFloat(filled_sweep / 2.0));
        var prev_filled_angle = start_angle;
        for (0..filled_segments) |i| {
            const angle = start_angle + (filled_sweep * @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(filled_segments)));
            const cr = @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(filled_segments));
            const seg_color = rpmColor(cr);
            const a1 = prev_filled_angle * std.math.pi / 180.0;
            const a2 = angle * std.math.pi / 180.0;
            const x1 = cx + radius * std.math.cos(a1);
            const y1 = cy + radius * std.math.sin(a1);
            const x2 = cx + radius * std.math.cos(a2);
            const y2 = cy + radius * std.math.sin(a2);
            rl.drawLineEx(.{ .x = x1, .y = y1 }, .{ .x = x2, .y = y2 }, thickness + 2.0, seg_color);
            prev_filled_angle = angle;
        }

        // Draw center RPM text
        var buf: [16]u8 = undefined;
        const rpm_text = if (tel.isSet(t.rpm)) std.fmt.bufPrint(&buf, "{d:.0}", .{t.rpm}) catch "--" else "--";
        const f = self.font(w.font_size);
        const tw = measure(f, rpm_text, w.font_size);
        drawText(f, rpm_text, cx - tw * 0.5, cy - w.font_size * 0.5, w.font_size, color(w.color));
    }

    fn drawTyres(self: *Renderer, w: *const layout.Widget, t: tel.Telemetry, u: units.Units, tick_ms: u32) void {
        const gap = w.gap;
        const bw = (w.w - gap) * 0.5;
        const bh = (w.h - gap) * 0.5;
        const pad: f32 = @max(4, w.font_size * 0.3);
        const f = self.font(w.font_size);
        const border_col = color(w.border);
        const track_col = color(w.track);
        const text_col = color(w.color);

        for (0..4) |i| {
            const c = tel.Corner.fromIndex(i);
            const x = w.x + @as(f32, @floatFromInt(i % 2)) * (bw + gap);
            const y = w.y + @as(f32, @floatFromInt(i / 2)) * (bh + gap);

            const temp_c = t.tyreTemp(c);
            const has_temp = tel.isSet(temp_c);
            const psi = t.pressure(c);
            const flat = t.connected and tel.isSet(psi) and psi < 0.5;

            var bg: rl.Color = if (has_temp) tyreTempColor(temp_c) else track_col;
            if (flat and (tick_ms / 150) % 2 == 0) bg = .{ .r = 255, .g = 0, .b = 0, .a = 255 };
            rl.drawRectangleRec(.{ .x = x, .y = y, .width = bw, .height = bh }, bg);
            const bw_width = if (w.border_width > 0) w.border_width else 2;
            rl.drawRectangleLinesEx(.{ .x = x, .y = y, .width = bw, .height = bh }, bw_width, border_col);

            const lbl = c.label();
            drawText(f, lbl, x + pad, y + pad * 0.7, w.font_size, text_col);

            if (w.show_pressure) {
                var buf: [24]u8 = undefined;
                const txt = if (t.connected and tel.isSet(psi))
                    std.fmt.bufPrint(&buf, "{d:.0} PSI", .{psi}) catch "?"
                else
                    "-- PSI";
                drawAligned(f, txt, x + pad, y + pad * 0.7, bw - pad * 2, .right, w.font_size, text_col);
            }

            const has_bars = w.show_brake or w.show_wear;
            const temp_y = if (has_bars) y + bh * 0.42 else y + bh - w.font_size - pad;
            if (has_temp) {
                var buf: [16]u8 = undefined;
                const txt = std.fmt.bufPrint(&buf, "{d:.0}{s}", .{ u.temp(temp_c), u.tempLabel() }) catch "?";
                drawAligned(f, txt, x + pad, temp_y, bw - pad * 2, .right, w.font_size, text_col);
            }

            if (w.show_brake) {
                const bt = t.brakeTemp(c);
                const ratio = if (tel.isSet(bt)) std.math.clamp(bt / 800.0, 0, 1) else 0;
                miniBar(x + pad, y + bh - 24, bw - pad * 2, 8, ratio, if (tel.isSet(bt)) brakeTempColor(bt) else .{ .r = 30, .g = 30, .b = 30, .a = 200 });
            }
            if (w.show_wear) {
                const wear = t.wear(c);
                if (tel.isSet(wear) and wear > self.wear_max[i]) self.wear_max[i] = wear;
                const ratio = if (tel.isSet(wear) and self.wear_max[i] > 0) std.math.clamp(wear / self.wear_max[i], 0, 1) else 0;
                miniBar(x + pad, y + bh - 13, bw - pad * 2, 7, ratio, if (tel.isSet(wear)) wearColor(ratio) else .{ .r = 30, .g = 30, .b = 30, .a = 200 });
            }
        }
    }

    fn drawLamp(self: *Renderer, w: *const layout.Widget, t: tel.Telemetry, tick_ms: u32) void {
        const enabled = channelBool(t, w.channel);
        const active = channelBool(t, w.channel2);
        const blink_ms: u32 = if (w.blink_ms > 0) w.blink_ms else 140;
        const flashing_on = active and (tick_ms / blink_ms) % 2 == 0;

        const r = widgetRect(w);
        const f = self.font(w.font_size);

        // Determine colors
        const off_bg = color(w.fill);
        const off_text = color(w.color2); // off text color
        const off_border = color(w.border);

        const on_bg = color(w.color); // main color = on background
        const on_text = color(w.label_color); // label_color = on text color
        const on_border = color(w.accent_color); // accent_color = on border

        // Determine current state
        const is_on = enabled or active;
        const is_flashing = active and flashing_on;

        const bg_color = if (!is_on) off_bg else if (is_flashing) on_bg else on_bg;
        const text_color = if (!is_on) off_text else if (is_flashing) on_text else on_text;
        const border_color = if (!is_on) off_border else if (is_flashing) on_border else on_border;

        // Draw background
        rl.drawRectangleRec(r, bg_color);

        // Draw border
        const bw = if (w.border_width > 0) w.border_width else 2;
        rl.drawRectangleLinesEx(r, bw, border_color);

        // Draw label
        const tw = measure(f, w.label, w.font_size);
        drawText(f, w.label, w.x + (w.w - tw) * 0.5, w.y + (w.h - w.font_size) * 0.5, w.font_size, text_color);
    }

    fn drawGear(self: *Renderer, w: *const layout.Widget, t: tel.Telemetry, tick_ms: u32) void {
        var buf: [8]u8 = undefined;
        const gear_str = t.gear.format(&buf);
        const ratio = rpmRatio(t.rpm, t.max_rpm);
        const blink_ms: u32 = if (w.blink_ms > 0) w.blink_ms else 80;
        const flash = ratio > w.threshold and (tick_ms / blink_ms) % 2 == 0;

        const r = widgetRect(w);

        // Draw background and border
        const bg = color(w.fill);
        if (bg.a > 0) rl.drawRectangleRec(r, bg);
        if (w.border_width > 0) rl.drawRectangleLinesEx(r, w.border_width, color(w.border));

        if (flash) {
            const fill = color(w.fill);
            if (fill.a > 0) rl.drawRectangleRec(r, fill);
        }

        const txt_col: rl.Color = if (flash) (if (w.flash_color.len > 0) color(w.flash_color) else color(w.color2))
            else if (t.gear.value < 0 and t.gear.known) (if (w.reverse_color.len > 0) color(w.reverse_color) else color(w.color2))
            else color(w.color);

        const f = self.font(w.font_size);
        const tw = measure(f, gear_str, w.font_size);

        // Use @\"align\" for horizontal alignment, text_offset_y for vertical offset
        var text_x: f32 = w.x;
        switch (w.@"align") {
            .left => text_x = w.x + 4,
            .center => text_x = w.x + (w.w - tw) * 0.5,
            .right => text_x = w.x + w.w - tw - 4,
        }
        drawText(f, gear_str, text_x, w.y + w.text_offset_y, w.font_size, txt_col);
    }

    fn drawShiftLight(self: *Renderer, w: *const layout.Widget, t: tel.Telemetry, tick_ms: u32) void {
        _ = self;
        const ratio = rpmRatio(t.rpm, t.max_rpm);
        if (ratio <= w.threshold) return;
        const blink_ms: u32 = w.blink_ms; // 0 = solid, >0 = flash interval
        if (blink_ms > 0 and (tick_ms / blink_ms) % 2 != 0) return;
        const r = widgetRect(w);
        rl.drawRectangleRec(r, color(w.fill));
        if (w.border_width > 0) rl.drawRectangleLinesEx(r, w.border_width, color(w.border));
    }

        switch (w.orientation) {
            .horizontal => {
                const row_h = (w.h - w.gap * @as(f32, @floatFromInt(n - 1))) / @as(f32, @floatFromInt(n));
                const bar_h = @min(row_h, 16);
                for (list[0..n], 0..) |p, i| {
                    const y = w.y + (@as(f32, @floatFromInt(i)) * (row_h + w.gap));
                    const lw = label_size * 1.6;
                    drawText(f, p.label, w.x, y - 3, label_size, label_col);
                    const bx = w.x + lw;
                    const bw = w.w - lw;
                    rl.drawRectangleRec(.{ .x = bx, .y = y, .width = bw, .height = bar_h }, color(w.track));
                    const filled = bw * std.math.clamp(p.v, 0, 1);
                    if (filled > 0) rl.drawRectangleRec(.{ .x = bx, .y = y, .width = filled, .height = bar_h }, p.col);
                    rl.drawRectangleLinesEx(.{ .x = bx, .y = y, .width = bw, .height = bar_h }, 1, color(w.border));
                }
            },
            .vertical => {
                const col_w = (w.w - w.gap * @as(f32, @floatFromInt(n - 1))) / @as(f32, @floatFromInt(n));
                const bar_h = w.h;
                for (list[0..n], 0..) |p, i| {
                    const x = w.x + (@as(f32, @floatFromInt(i)) * (col_w + w.gap));
                    rl.drawRectangleRec(.{ .x = x, .y = w.y, .width = col_w, .height = bar_h }, color(w.track));
                    const filled = bar_h * std.math.clamp(p.v, 0, 1);
                    if (filled > 0) rl.drawRectangleRec(.{ .x = x, .y = w.y + bar_h - filled, .width = col_w, .height = filled }, p.col);
                    rl.drawRectangleLinesEx(.{ .x = x, .y = w.y, .width = col_w, .height = bar_h }, 1, color(w.border));
                    const tw = measure(f, p.label, label_size);
                    drawText(f, p.label, x + (col_w - tw) * 0.5, w.y + bar_h - label_size - 5, label_size, label_col);
                }
            },
        }
    }

    fn drawWaiting(self: *Renderer, w: *const layout.Widget, t: tel.Telemetry) void {
        if (t.connected and (t.race_on == null or t.race_on.?)) return;
        const f = self.font(w.font_size);
        drawAligned(f, w.text, w.x, w.y, w.w, w.@"align", w.font_size, color(w.color));
    }

    fn loadTextureFile(self: *Renderer, rel: []const u8) ?rl.Texture2D {
        const full = if (std.fs.path.isAbsolute(rel))
            self.allocator.dupe(u8, rel) catch return null
        else
            std.fs.path.join(self.allocator, &.{ self.data_dir, rel }) catch return null;
        defer self.allocator.free(full);
        const z = self.allocator.dupeSentinel(u8, full, 0) catch return null;
        defer self.allocator.free(z);
        const loaded = rl.loadTexture(z) catch return null;
        rl.setTextureFilter(loaded, .bilinear);
        return loaded;
    }

    fn textureFor(self: *Renderer, rel: []const u8) ?rl.Texture2D {
        if (rel.len == 0) return null;
        for (self.textures.items) |*e| {
            if (!std.mem.eql(u8, e.path, rel)) continue;
            if (e.ok) return e.texture;
            const now = rl.getTime();
            if (now < e.retry_at) return null;
            if (self.loadTextureFile(rel)) |tex| {
                e.texture = tex;
                e.ok = true;
                return tex;
            }
            e.retry_at = now + 1.0;
            return null;
        }
        const tex_opt = self.loadTextureFile(rel);
        if (tex_opt == null and self.textures.items.len > 256) return null;
        const path_dup = self.allocator.dupe(u8, rel) catch {
            if (tex_opt) |t| rl.unloadTexture(t);
            return null;
        };
        self.textures.append(self.allocator, .{
            .path = path_dup,
            .texture = tex_opt orelse undefined,
            .ok = tex_opt != null,
            .retry_at = if (tex_opt == null) rl.getTime() + 1.0 else 0,
        }) catch {
            self.allocator.free(path_dup);
            if (tex_opt) |t| rl.unloadTexture(t);
            return null;
        };
        return tex_opt;
    }

    fn drawImageWidget(self: *Renderer, w: *const layout.Widget, t: tel.Telemetry) void {
        const r = widgetRect(w);
        const bg = color(w.track);
        if (bg.a > 0) rl.drawRectangleRec(r, bg);
        if (w.border_width > 0) rl.drawRectangleLinesEx(r, w.border_width, color(w.border));

        const raw = tel.value(t, w.channel, w.corner);
        const active = tel.isSet(raw) and raw >= w.threshold;
        const rel = if (active and w.image_on.len > 0) w.image_on else w.image_off;
        if (rel.len == 0) return;

        const tex = self.textureFor(rel) orelse {
            rl.drawRectangleLinesEx(r, 1, color("#ff6b6b"));
            const f = self.font(14);
            drawAligned(f, "missing image", w.x + 4, w.y + (w.h - 14) * 0.5, w.w - 8, .center, 14, color("#ff6b6b"));
            return;
        };

        const src = rl.Rectangle{ .x = 0, .y = 0, .width = @floatFromInt(tex.width), .height = @floatFromInt(tex.height) };
        if (tex.width <= 0 or tex.height <= 0) return;
        const scale = @min(r.width / @as(f32, @floatFromInt(tex.width)), r.height / @as(f32, @floatFromInt(tex.height)));
        const dw = @as(f32, @floatFromInt(tex.width)) * scale;
        const dh = @as(f32, @floatFromInt(tex.height)) * scale;
        const dst = rl.Rectangle{
            .x = r.x + (r.width - dw) * 0.5,
            .y = r.y + (r.height - dh) * 0.5,
            .width = dw,
            .height = dh,
        };
        const alpha: u8 = @intFromFloat(std.math.clamp(w.opacity, 0, 1) * 255.0);
        rl.drawTexturePro(tex, src, dst, .{ .x = 0, .y = 0 }, 0, .{ .r = 255, .g = 255, .b = 255, .a = alpha });
    }
};

fn widgetRect(w: anytype) rl.Rectangle {
    return .{ .x = w.x, .y = w.y, .width = w.w, .height = w.h };
}

fn channelBool(t: tel.Telemetry, ch: tel.Channel) bool {
    const v = tel.value(t, ch, .fl);
    return tel.isSet(v) and v >= 0.5;
}

fn autoMax(ch: tel.Channel, t: tel.Telemetry, u: units.Units, override: ?units.System) f32 {
    _ = override;
    return switch (ch) {
        .rpm => if (tel.isSet(t.max_rpm)) t.max_rpm else 9000,
        .fuel => 100,
        .power => if (tel.isSet(t.power_w)) u.power(t.power_w) else 1,
        .torque => if (tel.isSet(t.torque_nm)) u.torque(t.torque_nm) else 1,
        .boost => if (tel.isSet(t.boost_bar)) u.boost(t.boost_bar) else 1,
        .speed => 300,
        else => 1,
    };
}

/// Dynamic unit text for `text` widgets bound to a channel (e.g. MPH / KM/H).
pub fn channelUnitLabel(ch: tel.Channel, u: units.Units, override: ?units.System) []const u8 {
    var sys = u;
    if (override) |s| sys.system = s;
    return switch (ch) {
        .speed => sys.speedLabel(),
        .power => sys.powerLabel(),
        .torque => sys.torqueLabel(),
        .boost => sys.boostLabel(),
        .distance => sys.distanceLabel(),
        .tyre_temp, .brake_temp, .water_temp => sys.tempLabel(),
        .tyre_pressure => sys.pressureLabel(),
        else => "",
    };
}

/// Converts a canonical value into the display unit for a channel.
pub fn convert(ch: tel.Channel, raw: f32, u: units.Units, override: ?units.System) f32 {
    var sys = u;
    if (override) |s| sys.system = s;
    return switch (ch) {
        .speed => sys.speed(raw),
        .power => sys.power(raw),
        .torque => sys.torque(raw),
        .boost => sys.boost(raw),
        .distance => sys.distance(raw),
        .tyre_temp, .brake_temp, .water_temp => sys.temp(raw),
        else => raw,
    };
}

pub fn fmtNum(buf: []u8, v: f32, decimals: u8) []const u8 {
    return switch (decimals) {
        0 => std.fmt.bufPrint(buf, "{d:.0}", .{v}) catch "?",
        1 => std.fmt.bufPrint(buf, "{d:.1}", .{v}) catch "?",
        2 => std.fmt.bufPrint(buf, "{d:.2}", .{v}) catch "?",
        else => std.fmt.bufPrint(buf, "{d:.3}", .{v}) catch "?",
    };
}

// ---------------------------------------------------------------------------
// Colours
// ---------------------------------------------------------------------------

pub fn parseColor(s: []const u8) ?rl.Color {
    if (s.len < 7 or s[0] != '#') return null;
    const r = std.fmt.parseInt(u8, s[1..3], 16) catch return null;
    const g = std.fmt.parseInt(u8, s[3..5], 16) catch return null;
    const b = std.fmt.parseInt(u8, s[5..7], 16) catch return null;
    const a: u8 = if (s.len >= 9) std.fmt.parseInt(u8, s[7..9], 16) catch 255 else 255;
    return .{ .r = r, .g = g, .b = b, .a = a };
}

pub fn color(s: []const u8) rl.Color {
    return parseColor(s) orelse .{ .r = 255, .g = 0, .b = 255, .a = 255 };
}

pub fn rpmColor(ratio: f32) rl.Color {
    const r = std.math.clamp(ratio, 0, 1);
    if (r < 0.7) {
        const t = r / 0.7;
        return .{ .r = @intFromFloat(255 * t), .g = 255, .b = 0, .a = 255 };
    }
    if (r < 0.9) {
        const t = (r - 0.7) / 0.2;
        return .{ .r = 255, .g = @intFromFloat(255 * (1 - t)), .b = 0, .a = 255 };
    }
    const t = (r - 0.9) / 0.1;
    return .{ .r = 255, .g = @intFromFloat(100 * (1 - t)), .b = 0, .a = 255 };
}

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

pub fn wearColor(remaining01: f32) rl.Color {
    const r = std.math.clamp(remaining01, 0.0, 1.0);
    if (r < 0.5) {
        const t = r / 0.5;
        return .{ .r = 230, .g = @intFromFloat(60 + 160 * t), .b = 30, .a = 255 };
    }
    const t = (r - 0.5) / 0.5;
    return .{ .r = @intFromFloat(230 + (40 - 230) * t), .g = 210, .b = 40, .a = 255 };
}

pub fn rpmRatio(rpm: f32, max_rpm: f32) f32 {
    if (!tel.isSet(rpm)) return 0;
    const max = @max(100.0, if (tel.isSet(max_rpm)) max_rpm else 9000.0);
    return std.math.clamp(rpm / max, 0.0, 1.0);
}

// ---------------------------------------------------------------------------
// Text helpers
// ---------------------------------------------------------------------------

fn toZ(buf: []u8, text: []const u8) ?[:0]const u8 {
    if (text.len + 1 > buf.len) return null;
    @memcpy(buf[0..text.len], text);
    buf[text.len] = 0;
    return buf[0..text.len :0];
}

pub fn measure(f: rl.Font, text: []const u8, size: f32) f32 {
    var buf: [256]u8 = undefined;
    const z = toZ(&buf, text) orelse return 0;
    return rl.measureTextEx(f, z, size, 1).x;
}

pub fn drawText(f: rl.Font, text: []const u8, x: f32, y: f32, size: f32, col: rl.Color) void {
    var buf: [256]u8 = undefined;
    const z = toZ(&buf, text) orelse return;
    rl.drawTextEx(f, z, .{ .x = x, .y = y }, size, 1, col);
}

fn drawAligned(f: rl.Font, text: []const u8, x: f32, y: f32, w: f32, alignment: layout.Align, size: f32, col: rl.Color) void {
    const tw = measure(f, text, size);
    const tx = switch (alignment) {
        .left => x,
        .center => x + (w - tw) * 0.5,
        .right => x + w - tw,
    };
    drawText(f, text, tx, y, size, col);
}

fn miniBar(x: f32, y: f32, w: f32, h: f32, ratio: f32, col: rl.Color) void {
    rl.drawRectangleRec(.{ .x = x, .y = y, .width = w, .height = h }, .{ .r = 22, .g = 22, .b = 22, .a = 200 });
    const filled = w * std.math.clamp(ratio, 0, 1);
    if (filled > 0) rl.drawRectangleRec(.{ .x = x, .y = y, .width = filled, .height = h }, col);
}

test "color parsing" {
    const c = parseColor("#ff8000").?;
    try std.testing.expectEqual(@as(u8, 255), c.r);
    try std.testing.expectEqual(@as(u8, 128), c.g);
    try std.testing.expectEqual(@as(u8, 0), c.b);
    try std.testing.expectEqual(@as(u8, 255), c.a);

    const t = parseColor("#00b47878").?;
    try std.testing.expectEqual(@as(u8, 0x78), t.a);

    try std.testing.expect(parseColor("nope") == null);
}

test "number formatting" {
    var buf: [32]u8 = undefined;
    try std.testing.expectEqualStrings("123", fmtNum(&buf, 123.4, 0));
    try std.testing.expectEqualStrings("123.4", fmtNum(&buf, 123.44, 1));
}

test "rpm ratio" {
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), rpmRatio(4500, 9000), 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 0), rpmRatio(tel.nan, 9000), 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 1), rpmRatio(20000, 9000), 0.001);
}
