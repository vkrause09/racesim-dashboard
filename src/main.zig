const simdash = @import("simdash");

pub fn main(init: std.process.Init) !void {
    return simdash.ui.main(init);
}

const std = @import("std");
