//! simdash — universal sim-racing dashboard runtime, launcher, and editor.

pub const telemetry = @import("telemetry.zig");
pub const backend = @import("backend.zig");
pub const config = @import("config.zig");
pub const layout = @import("layout.zig");
pub const render = @import("render.zig");
pub const units = @import("units.zig");
pub const paths = @import("paths.zig");
pub const builtins = @import("builtins.zig");
pub const font = @import("font.zig");
pub const ui = @import("ui.zig");

pub const forza = @import("backends/forza.zig");
pub const assetto = @import("backends/assetto.zig");
pub const demo = @import("backends/demo.zig");
