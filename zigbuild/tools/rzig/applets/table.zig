//! Every applet by name: the groups' lists joined. A group file
//! (g_<group>.zig) has `pub const entries`, its applets' names and run
//! functions; a name is in one group only (the test checks).
const std = @import("std");
const applet = @import("applet.zig");

pub const entries = @import("g_model.zig").entries ++
    @import("g_fs1.zig").entries ++
    @import("g_fs2.zig").entries ++
    @import("g_text1.zig").entries ++
    @import("g_text2.zig").entries ++
    @import("g_misc.zig").entries ++
    @import("g_sum.zig").entries ++
    @import("g_diff.zig").entries ++
    @import("g_grep.zig").entries ++
    @import("g_sed.zig").entries ++
    @import("g_find.zig").entries ++
    @import("g_awk.zig").entries ++
    @import("g_sh.zig").entries;

pub fn find(name: []const u8) ?applet.Entry {
    for (entries) |e| if (std.mem.eql(u8, e.name, name)) return e;
    return null;
}

test "a name is in the table once" {
    for (entries, 0..) |a, i| for (entries[i + 1 ..]) |b| {
        if (std.mem.eql(u8, a.name, b.name)) {
            std.debug.print("{s} is in the table twice\n", .{a.name});
            return error.TestUnexpectedResult;
        }
    };
    try std.testing.expect(find("cat") != null);
    try std.testing.expect(find("no-such-applet") == null);
}

test {
    _ = @import("applet.zig");
    _ = @import("opts.zig");
    _ = @import("casetest.zig");
    _ = @import("exec.zig");
    _ = @import("winpath.zig");
    _ = @import("regex.zig");
    _ = @import("fnmatch.zig");
    _ = @import("glob.zig");
    _ = @import("g_model.zig");
    _ = @import("g_fs1.zig");
    _ = @import("g_fs2.zig");
    _ = @import("g_text1.zig");
    _ = @import("g_text2.zig");
    _ = @import("g_misc.zig");
    _ = @import("g_sum.zig");
    _ = @import("g_diff.zig");
    _ = @import("g_grep.zig");
    _ = @import("g_sed.zig");
    _ = @import("g_find.zig");
    _ = @import("g_awk.zig");
    _ = @import("g_sh.zig");
    _ = @import("e2e.zig");
}
