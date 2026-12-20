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
    opacity: f32 = 1.0,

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
        if (self.font_count >= max_fonts) {
            if (self.fonts[0].custom) rl.unloadFont(self.fonts[0].font);
            var i: usize = 1;
            while (i < max_fonts) : (i += 1) self.fonts[i - 1] = self.fonts[i];
            self.font_count = max_fonts - 1;
        }
        self.fonts[self.font_count] = .{ .size = size, .font = f, .custom = custom };
        self.font_count += 1;
        return f;
    }

    fn tint(self: *Renderer, c: rl.Color) rl.Color {
        var out = c;
        out.a = @intFromFloat(std.math.clamp(
            @round(@as(f32, @floatFromInt(c.a)) * std.math.clamp(self.opacity, 0.0, 1.0)),
            0.0,
            255.0,
        ));
        return out;
    }

    fn col(self: *Renderer, s: []const u8) rl.Color {
        return self.tint(parseColor(s) orelse .{ .r = 255, .g = 0, .b = 255, .a = 255 });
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
        const prev_opacity = self.opacity;
        self.opacity = std.math.clamp(w.opacity, 0.0, 1.0);
        defer self.opacity = prev_opacity;
        const rotated = w.rotation != 0;
        if (rotated) {
            const cx = w.x + w.w * 0.5;
            const cy = w.y + w.h * 0.5;
            rl.gl.rlPushMatrix();
            rl.gl.rlTranslatef(cx, cy, 0);
            rl.gl.rlRotatef(w.rotation, 0, 0, 1);
            rl.gl.rlTranslatef(-cx, -cy, 0);
        }
        defer {
            if (rotated) rl.gl.rlPopMatrix();
        }
        switch (w.kind) {
            .panel => self.drawPanel(w),
            .text => self.drawTextWidget(w, u),
            .value => self.drawValue(w, t, u),
            .bar => self.drawBar(w, t, u),
            .tach => self.drawTach(w, t),
            .tyres => self.drawTyres(w, t, u, tick_ms),
            .lamp => self.drawLamp(w, t, tick_ms),
            .gear => self.drawGear(w, t, tick_ms),
            .shift_light => self.drawShiftLight(w, t, tick_ms),
            .waiting => self.drawWaiting(w, t, u),
            .image => self.drawImageWidget(w, t),
        }
    }

    fn drawPanel(self: *Renderer, w: *const layout.Widget) void {
        const r = widgetRect(w);
        fillShape(r, w.shape, w.corner_radius, self.col(w.fill));
        if (w.border_width > 0) strokeShape(r, w.shape, w.corner_radius, w.border_width, self.col(w.border));
    }

    fn widgetBg(self: *Renderer, w: *const layout.Widget, r: rl.Rectangle) void {
        const fill = self.col(w.fill);
        if (fill.a > 0) fillShape(r, w.shape, w.corner_radius, fill);
        if (w.border_width > 0) strokeShape(r, w.shape, w.corner_radius, w.border_width, self.col(w.border));
    }

    fn drawTextWidget(self: *Renderer, w: *const layout.Widget, u: units.Units) void {
        const f = self.font(w.font_size);
        const r = widgetRect(w);
        if (w.channel != .none) {
            const txt = channelUnitLabel(w.channel, u, w.unit_override);
            if (txt.len > 0) drawTextIn(f, txt, r, w.@"align", w.valign, w.font_size, self.col(w.color), w.text_offset_y);
            return;
        }
        if (w.text.len == 0) return;
        drawTextIn(f, w.text, r, w.@"align", w.valign, w.font_size, self.col(w.color), w.text_offset_y);
    }

    fn drawValue(self: *Renderer, w: *const layout.Widget, t: tel.Telemetry, u: units.Units) void {
        const raw = tel.value(t, w.channel, w.corner);
        const f = self.font(w.font_size);
        const r = widgetRect(w);

        self.widgetBg(w, r);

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
                    drawTextIn(f, txt, r, w.@"align", w.valign, w.font_size, self.col(w.color), w.text_offset_y);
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
        drawTextIn(f, txt, r, w.@"align", w.valign, w.font_size, self.col(w.color), w.text_offset_y);
    }

    fn drawBar(self: *Renderer, w: *const layout.Widget, t: tel.Telemetry, u: units.Units) void {
        const raw = tel.value(t, w.channel, w.corner);
        const v = if (tel.isSet(raw)) convert(w.channel, raw, u, w.unit_override) else w.min;
        const max = if (w.max > 0) w.max else autoMax(w.channel, t, u, w.unit_override);
        const ratio = if (max > w.min) std.math.clamp((v - w.min) / (max - w.min), 0, 1) else 0;

        const vertical = w.orientation == .vertical;
        const has_label = w.show_label and w.label.len > 0;
        const label_w: f32 = if (has_label and !vertical) w.font_size * 1.6 else 0;
        const label_col = if (w.label_color.len > 0) self.col(w.label_color) else self.col(w.border);
        if (has_label and !vertical) {
            const f = self.font(w.font_size);
            drawAligned(f, w.label, w.x, w.y + (w.h - w.font_size) * 0.5, label_w, .left, w.font_size, label_col);
        }

        const track = widgetRect(.{ .x = w.x + label_w, .y = w.y, .w = w.w - label_w, .h = w.h });

        if (w.shape == .circle) {
            self.drawArcGauge(w, track, ratio, self.col(w.fill));
            return;
        }

        fillShape(track, w.shape, w.corner_radius, self.col(w.track));
        switch (w.orientation) {
            .horizontal => {
                const filled = track.width * ratio;
                if (filled > 0) {
                    const fr = rl.Rectangle{ .x = track.x, .y = track.y, .width = filled, .height = track.height };
                    fillShape(fr, w.shape, w.corner_radius, self.col(w.fill));
                }
            },
            .vertical => {
                const filled = track.height * ratio;
                if (filled > 0) {
                    const fr = rl.Rectangle{ .x = track.x, .y = track.y + track.height - filled, .width = track.width, .height = filled };
                    fillShape(fr, w.shape, w.corner_radius, self.col(w.fill));
                }
            },
        }
        if (w.border_width > 0) strokeShape(track, w.shape, w.corner_radius, w.border_width, self.col(w.border));
        if (has_label and vertical) {
            const f = self.font(w.font_size);
            const tw = measure(f, w.label, w.font_size);
            drawText(f, w.label, track.x + (track.width - tw) * 0.5, track.y + track.height - w.font_size - 4, w.font_size, label_col);
        }
    }

    fn drawPanelOrTachBg(w: *const layout.Widget, r: rl.Rectangle, track_col: rl.Color) void {
        if (w.shape == .circle) {
            fillShape(r, .circle, w.corner_radius, track_col);
        } else {
            fillShape(r, w.shape, w.corner_radius, track_col);
        }
    }

    fn drawTach(self: *Renderer, w: *const layout.Widget, t: tel.Telemetry) void {
        const ratio = rpmRatio(t.rpm, t.max_rpm);
        const r = widgetRect(w);

        if (w.shape == .circle) {
            self.drawArcGauge(w, r, ratio, null);
            if (w.show_center_text) {
                var buf: [16]u8 = undefined;
                const rpm_text = if (tel.isSet(t.rpm)) std.fmt.bufPrint(&buf, "{d:.0}", .{t.rpm}) catch "--" else "--";
                const f = self.font(w.font_size);
                drawTextIn(f, rpm_text, r, .center, .middle, w.font_size, self.col(w.color), 0);
            }
            return;
        }

        drawPanelOrTachBg(w, r, self.col(w.track));
        if (w.border_width > 0) strokeShape(r, w.shape, w.corner_radius, w.border_width, self.col(w.border));

        // Optional accent edge line.
        if (w.accent_color.len > 0) {
            const edge_h: f32 = 3.0;
            const edge_col = self.col(w.accent_color);
            switch (w.edge) {
                .bottom => rl.drawRectangleRec(.{ .x = r.x, .y = r.y + r.height - edge_h, .width = r.width, .height = edge_h }, edge_col),
                .top => rl.drawRectangleRec(.{ .x = r.x, .y = r.y, .width = r.width, .height = edge_h }, edge_col),
                .left => rl.drawRectangleRec(.{ .x = r.x, .y = r.y, .width = edge_h, .height = r.height }, edge_col),
                .right => rl.drawRectangleRec(.{ .x = r.x + r.width - edge_h, .y = r.y, .width = edge_h, .height = r.height }, edge_col),
            }
        }

        const filled_w = r.width * ratio;
        if (filled_w <= 0) return;
        const low = self.col(w.fill);
        const high = if (w.color2.len > 0) self.col(w.color2) else self.col(w.color);

        if (w.segments > 0) {
            const n: usize = w.segments;
            const block_w = r.width / @as(f32, @floatFromInt(n));
            const gap_px = @max(1.0, block_w * 0.08);
            const filled_blocks: usize = @min(n, @as(usize, @intFromFloat(@floor(ratio * @as(f32, @floatFromInt(n)) + 0.0001))));
            var i: usize = 0;
            while (i < filled_blocks) : (i += 1) {
                const cr = (@as(f32, @floatFromInt(i)) + 0.5) / @as(f32, @floatFromInt(n));
                const seg_col = if (w.gradient) mixColor(low, high, cr) else low;
                rl.drawRectangleRec(.{
                    .x = r.x + block_w * @as(f32, @floatFromInt(i)),
                    .y = r.y,
                    .width = @max(1.0, block_w - gap_px),
                    .height = r.height,
                }, seg_col);
            }
        } else if (w.gradient) {
            const slices = @max(2, @as(usize, @intFromFloat(@ceil(filled_w / 4.0))));
            var i: usize = 0;
            while (i < slices) : (i += 1) {
                const x0 = filled_w * @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(slices));
                const x1 = filled_w * @as(f32, @floatFromInt(i + 1)) / @as(f32, @floatFromInt(slices));
                const cr = ((x0 + x1) * 0.5) / r.width;
                rl.drawRectangleRec(.{ .x = r.x + x0, .y = r.y, .width = x1 - x0 + 0.5, .height = r.height }, mixColor(low, high, cr));
            }
        } else {
            rl.drawRectangleRec(.{ .x = r.x, .y = r.y, .width = filled_w, .height = r.height }, low);
        }
    }

    /// Shared ring/arc gauge used by circular bars and circular tachs.
    fn drawArcGauge(self: *Renderer, w: *const layout.Widget, r: rl.Rectangle, ratio: f32, solid_override: ?rl.Color) void {
        const cx = r.x + r.width * 0.5;
        const cy = r.y + r.height * 0.5;
        // The ring spans the full widget half-size so its outer edge is flush
        // with the shape outline; borders are drawn inward from that edge.
        const outer = @max(2.0, @min(r.width, r.height) * 0.5);
        const thickness_default = @max(4.0, outer * 0.18);
        const thickness = std.math.clamp(if (w.bar_thickness > 0) w.bar_thickness else thickness_default, 2.0, outer);
        const inner = @max(0.0, outer - thickness);
        const start = w.start_angle;
        const arc = std.math.clamp(w.arc_degrees, 1.0, 360.0);
        const center = rl.Vector2{ .x = cx, .y = cy };
        const track_col = self.col(w.track);
        const low = solid_override orelse self.col(w.fill);
        const high = if (w.color2.len > 0) self.col(w.color2) else self.col(w.color);
        const r_clamped = std.math.clamp(ratio, 0.0, 1.0);

        if (w.segments > 0) {
            const n: usize = w.segments;
            const span = arc / @as(f32, @floatFromInt(n));
            const gap = @min(4.0, span * 0.18);
            const seg_sweep = @max(0.4, span - gap);
            const filled_count = @min(n, @as(usize, @intFromFloat(@floor(r_clamped * @as(f32, @floatFromInt(n)) + 0.0001))));
            var i: usize = 0;
            while (i < n) : (i += 1) {
                const a0 = start + span * @as(f32, @floatFromInt(i)) + gap * 0.5;
                const seg_col = if (i < filled_count)
                    (if (w.gradient)
                        mixColor(low, high, (@as(f32, @floatFromInt(i)) + 0.5) / @as(f32, @floatFromInt(n)))
                    else
                        low)
                else
                    track_col;
                const ring_segments: i32 = @intFromFloat(std.math.clamp(@ceil(seg_sweep / 2.0), 4.0, 64.0));
                rl.drawRing(center, inner, outer, a0, a0 + seg_sweep, ring_segments, seg_col);
            }
        } else {
            rl.drawRing(center, inner, outer, start, start + arc, 64, track_col);
            if (r_clamped > 0) {
                const sweep = arc * r_clamped;
                if (w.gradient and w.color.len > 0) {
                    const step: f32 = 3.0;
                    var a: f32 = 0.0;
                    while (a < sweep) : (a += step) {
                        const a0 = start + a;
                        const a1 = start + @min(sweep, a + step) + 0.4;
                        const cr = (a / arc);
                        rl.drawRing(center, inner, outer, a0, a1, 6, mixColor(low, high, cr));
                    }
                } else {
                    rl.drawRing(center, inner, outer, start, start + sweep, 64, low);
                }
            }
        }

        if (w.border_width > 0) {
            rl.drawCircleLinesEx(center, outer, w.border_width, self.col(w.border));
        }
    }

    fn drawTyres(self: *Renderer, w: *const layout.Widget, t: tel.Telemetry, u: units.Units, tick_ms: u32) void {
        const gap = w.gap;
        const bw = @max(1.0, (w.w - gap) * 0.5);
        const bh = @max(1.0, (w.h - gap) * 0.5);
        const pad: f32 = @max(4, w.font_size * 0.3);
        const f = self.font(w.font_size);
        const border_col = self.col(w.border);
        const fill_col = self.col(w.fill);
        const track_col = self.col(w.track);
        const text_col: rl.Color = if (w.color.len > 0) self.col(w.color) else self.tint(.{ .r = 255, .g = 255, .b = 255, .a = 255 });

        for (0..4) |i| {
            const c = tel.Corner.fromIndex(i);
            const x = w.x + @as(f32, @floatFromInt(i % 2)) * (bw + gap);
            const y = w.y + @as(f32, @floatFromInt(i / 2)) * (bh + gap);

            const temp_c = t.tyreTemp(c);
            const has_temp = tel.isSet(temp_c);
            const psi = t.pressure(c);
            const flat = t.connected and tel.isSet(psi) and psi < 0.5;

            var bg: rl.Color = if (w.temp_colors)
                (if (has_temp) self.tint(tyreTempColor(temp_c)) else track_col)
            else
                fill_col;
            if (flat and (tick_ms / 150) % 2 == 0) bg = self.tint(.{ .r = 255, .g = 0, .b = 0, .a = 255 });
            const cell = rl.Rectangle{ .x = x, .y = y, .width = bw, .height = bh };
            fillShape(cell, w.shape, w.corner_radius, bg);
            if (w.border_width > 0) strokeShape(cell, w.shape, w.corner_radius, w.border_width, border_col);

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
            if (has_temp or !w.temp_colors) {
                var buf: [16]u8 = undefined;
                const txt = if (has_temp)
                    std.fmt.bufPrint(&buf, "{d:.0}{s}", .{ u.temp(temp_c), u.tempLabel() }) catch "?"
                else
                    "--";
                drawAligned(f, txt, x + pad, temp_y, bw - pad * 2, .right, w.font_size, text_col);
            }

            if (w.show_brake) {
                const bt = t.brakeTemp(c);
                const ratio = if (tel.isSet(bt)) std.math.clamp(bt / 800.0, 0, 1) else 0;
                const brake_col = if (tel.isSet(bt)) self.tint(brakeTempColor(bt)) else self.tint(.{ .r = 30, .g = 30, .b = 30, .a = 200 });
                self.miniBar(x + pad, y + bh - 24, bw - pad * 2, 8, ratio, brake_col);
            }
            if (w.show_wear) {
                const wear = t.wear(c);
                if (tel.isSet(wear) and wear > self.wear_max[i]) self.wear_max[i] = wear;
                const ratio = if (tel.isSet(wear) and self.wear_max[i] > 0) std.math.clamp(wear / self.wear_max[i], 0, 1) else 0;
                const wear_col = if (tel.isSet(wear)) self.tint(wearColor(ratio)) else self.tint(.{ .r = 30, .g = 30, .b = 30, .a = 200 });
                self.miniBar(x + pad, y + bh - 13, bw - pad * 2, 7, ratio, wear_col);
            }
        }
    }

    fn miniBar(self: *Renderer, x: f32, y: f32, w: f32, h: f32, ratio: f32, fill_col: rl.Color) void {
        rl.drawRectangleRec(.{ .x = x, .y = y, .width = w, .height = h }, self.tint(.{ .r = 22, .g = 22, .b = 22, .a = 200 }));
        const filled = w * std.math.clamp(ratio, 0, 1);
        if (filled > 0) rl.drawRectangleRec(.{ .x = x, .y = y, .width = filled, .height = h }, fill_col);
    }

    fn drawLamp(self: *Renderer, w: *const layout.Widget, t: tel.Telemetry, tick_ms: u32) void {
        const enabled = channelBool(t, w.channel);
        const active = channelBool(t, w.channel2);
        const blink_ms: u32 = if (w.blink_ms > 0) w.blink_ms else 140;
        const flashing_off = active and !w.solid and (tick_ms / blink_ms) % 2 != 0;

        const r = widgetRect(w);
        const f = self.font(w.font_size);

        const on_fill = if (w.on_fill.len > 0) self.col(w.on_fill) else self.col(w.color);
        const off_fill = if (w.off_fill.len > 0) self.col(w.off_fill) else self.col(w.fill);
        const on_text = if (w.on_text_color.len > 0)
            self.col(w.on_text_color)
        else if (w.label_color.len > 0)
            self.col(w.label_color)
        else
            self.tint(.{ .r = 0, .g = 0, .b = 0, .a = 255 });
        const off_text = if (w.off_text_color.len > 0)
            self.col(w.off_text_color)
        else
            self.tint(.{ .r = 0x77, .g = 0x77, .b = 0x77, .a = 255 });
        const on_border = if (w.on_border.len > 0)
            self.col(w.on_border)
        else if (w.accent_color.len > 0)
            self.col(w.accent_color)
        else
            self.col(w.border);
        const off_border = if (w.off_border.len > 0) self.col(w.off_border) else self.col(w.border);

        const is_on = (enabled or active) and !flashing_off;
        const bg_color = if (is_on) on_fill else off_fill;
        const text_color = if (is_on) on_text else off_text;
        const border_color = if (is_on) on_border else off_border;

        fillShape(r, w.shape, w.corner_radius, bg_color);
        if (w.border_width > 0) strokeShape(r, w.shape, w.corner_radius, w.border_width, border_color);

        drawTextIn(f, w.label, r, .center, .middle, w.font_size, text_color, 0);
    }

    fn drawGear(self: *Renderer, w: *const layout.Widget, t: tel.Telemetry, tick_ms: u32) void {
        var buf: [8]u8 = undefined;
        const gear_str = t.gear.format(&buf);
        const ratio = rpmRatio(t.rpm, t.max_rpm);
        const blink_ms: u32 = if (w.blink_ms > 0) w.blink_ms else 80;
        const flash = ratio > w.threshold and (tick_ms / blink_ms) % 2 == 0;

        const r = widgetRect(w);

        if (flash) {
            const fill = self.col(w.fill);
            if (fill.a > 0) fillShape(r, w.shape, w.corner_radius, fill);
        }
        if (w.border_width > 0) strokeShape(r, w.shape, w.corner_radius, w.border_width, self.col(w.border));

        const txt_col: rl.Color = if (flash)
            (if (w.flash_color.len > 0) self.col(w.flash_color) else self.col(w.color2))
        else if (t.gear.value < 0 and t.gear.known)
            (if (w.reverse_color.len > 0) self.col(w.reverse_color) else self.col(w.color2))
        else
            self.col(w.color);

        const f = self.font(w.font_size);
        drawTextIn(f, gear_str, r, w.@"align", w.valign, w.font_size, txt_col, w.text_offset_y);
    }

    fn drawShiftLight(self: *Renderer, w: *const layout.Widget, t: tel.Telemetry, tick_ms: u32) void {
        const ratio = rpmRatio(t.rpm, t.max_rpm);
        if (ratio <= w.threshold) return;
        const blink_ms: u32 = w.blink_ms; // 0 = solid, >0 = flash interval
        if (blink_ms > 0 and (tick_ms / blink_ms) % 2 != 0) return;
        const r = widgetRect(w);
        fillShape(r, w.shape, w.corner_radius, self.col(w.fill));
        if (w.border_width > 0) strokeShape(r, w.shape, w.corner_radius, w.border_width, self.col(w.border));
    }

    fn drawWaiting(self: *Renderer, w: *const layout.Widget, t: tel.Telemetry, u: units.Units) void {
        _ = u;
        if (t.connected and (t.race_on == null or t.race_on.?)) return;
        const f = self.font(w.font_size);
        const r = widgetRect(w);
        drawTextIn(f, w.text, r, w.@"align", w.valign, w.font_size, self.col(w.color), w.text_offset_y);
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
        const bg = self.col(w.track);
        if (bg.a > 0) fillShape(r, w.shape, w.corner_radius, bg);
        if (w.border_width > 0) strokeShape(r, w.shape, w.corner_radius, w.border_width, self.col(w.border));

        const raw = tel.value(t, w.channel, w.corner);
        const active = tel.isSet(raw) and raw >= w.threshold;
        const rel = if (active and w.image_on.len > 0) w.image_on else w.image_off;
        if (rel.len == 0) return;

        const tex = self.textureFor(rel) orelse {
            rl.drawRectangleLinesEx(r, 1, self.col("#ff6b6b"));
            const f = self.font(14);
            drawAligned(f, "missing image", w.x + 4, w.y + (w.h - 14) * 0.5, w.w - 8, .center, 14, self.col("#ff6b6b"));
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
        const alpha: u8 = @intFromFloat(std.math.clamp(self.opacity, 0, 1) * 255.0);
        rl.drawTexturePro(tex, src, dst, .{ .x = 0, .y = 0 }, 0, .{ .r = 255, .g = 255, .b = 255, .a = alpha });
    }
};

fn widgetRect(w: anytype) rl.Rectangle {
    return .{ .x = w.x, .y = w.y, .width = w.w, .height = w.h };
}

fn roundnessFor(r: rl.Rectangle, radius: f32) f32 {
    const m = @min(r.width, r.height);
    if (m <= 1.0) return 0.01;
    return std.math.clamp(radius / (m * 0.5), 0.01, 1.0);
}

fn fillShape(r: rl.Rectangle, shape: layout.Shape, corner_radius: f32, col: rl.Color) void {
    if (col.a == 0 or r.width <= 0 or r.height <= 0) return;
    switch (shape) {
        .rect => rl.drawRectangleRec(r, col),
        .rounded => rl.drawRectangleRounded(r, roundnessFor(r, corner_radius), 8, col),
        .circle => rl.drawCircleV(.{ .x = r.x + r.width * 0.5, .y = r.y + r.height * 0.5 }, @min(r.width, r.height) * 0.5, col),
    }
}

fn strokeShape(r: rl.Rectangle, shape: layout.Shape, corner_radius: f32, thick: f32, col: rl.Color) void {
    if (col.a == 0 or thick <= 0 or r.width <= 0 or r.height <= 0) return;
    switch (shape) {
        .rect => rl.drawRectangleLinesEx(r, thick, col),
        .rounded => rl.drawRectangleRoundedLinesEx(r, roundnessFor(r, corner_radius), 8, thick, col),
        .circle => rl.drawCircleLinesEx(
            .{ .x = r.x + r.width * 0.5, .y = r.y + r.height * 0.5 },
            @max(0.0, @min(r.width, r.height) * 0.5),
            @min(thick, @min(r.width, r.height) * 0.5),
            col,
        ),
    }
}

fn mixColor(a: rl.Color, b: rl.Color, t: f32) rl.Color {
    const k = std.math.clamp(t, 0, 1);
    const kf: f32 = k;
    return .{
        .r = @intFromFloat(@as(f32, @floatFromInt(a.r)) + (@as(f32, @floatFromInt(b.r)) - @as(f32, @floatFromInt(a.r))) * kf),
        .g = @intFromFloat(@as(f32, @floatFromInt(a.g)) + (@as(f32, @floatFromInt(b.g)) - @as(f32, @floatFromInt(a.g))) * kf),
        .b = @intFromFloat(@as(f32, @floatFromInt(a.b)) + (@as(f32, @floatFromInt(b.b)) - @as(f32, @floatFromInt(a.b))) * kf),
        .a = @intFromFloat(@as(f32, @floatFromInt(a.a)) + (@as(f32, @floatFromInt(b.a)) - @as(f32, @floatFromInt(a.a))) * kf),
    };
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
        .throttle, .brake, .clutch, .handbrake => 1,
        .progress => 100,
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
        .progress => raw * 100.0,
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

pub fn formatColor(buf: []u8, c: rl.Color) []const u8 {
    if (c.a == 255) {
        return std.fmt.bufPrint(buf, "#{x:0>2}{x:0>2}{x:0>2}", .{ c.r, c.g, c.b }) catch "#ffffff";
    }
    return std.fmt.bufPrint(buf, "#{x:0>2}{x:0>2}{x:0>2}{x:0>2}", .{ c.r, c.g, c.b, c.a }) catch "#ffffffff";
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

const TextYBounds = struct { top: f32, bottom: f32 };

fn textYBounds(f: rl.Font, text: []const u8, size: f32) TextYBounds {
    if (f.baseSize <= 0 or f.glyphs == null or f.recs == null) return .{ .top = 0, .bottom = size };
    const scale = size / @as(f32, @floatFromInt(f.baseSize));
    var found = false;
    var min_y: f32 = 0;
    var max_y: f32 = size;
    for (text) |b| {
        if (b == ' ' or b == '\t' or b == '\n' or b == '\r') continue;
        const idx = rl.getGlyphIndex(f, @intCast(b));
        if (idx < 0 or idx >= f.glyphCount) continue;
        const g = f.glyphs[@intCast(idx)];
        const rec = f.recs[@intCast(idx)];
        if (rec.height <= 0) continue;
        const top = (@as(f32, @floatFromInt(g.offsetY)) - @as(f32, @floatFromInt(f.glyphPadding))) * scale;
        const bottom = top + (rec.height + 2.0 * @as(f32, @floatFromInt(f.glyphPadding))) * scale;
        if (!found) {
            min_y = top;
            max_y = bottom;
            found = true;
        } else {
            min_y = @min(min_y, top);
            max_y = @max(max_y, bottom);
        }
    }
    if (!found) return .{ .top = 0, .bottom = size };
    return .{ .top = min_y, .bottom = max_y };
}

fn drawTextIn(f: rl.Font, text: []const u8, r: rl.Rectangle, alignment: layout.Align, valign: layout.VAlign, size: f32, col: rl.Color, offset_y: f32) void {
    const tw = measure(f, text, size);
    const tx = switch (alignment) {
        .left => r.x,
        .center => r.x + (r.width - tw) * 0.5,
        .right => r.x + r.width - tw,
    };
    const yb = textYBounds(f, text, size);
    const ty = switch (valign) {
        .top => r.y - yb.top,
        .middle => r.y + (r.height - (yb.bottom - yb.top)) * 0.5 - yb.top,
        .bottom => r.y + r.height - yb.bottom,
    } + offset_y;
    drawText(f, text, tx, ty, size, col);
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
