const std = @import("std");
const engine = @import("src/engine.zig");
const asm_ = @import("src/asm.zig");

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    const source = try std.fs.cwd().readFileAlloc(allocator, "brain.ant", 1024 * 1024);
    defer allocator.free(source);

    var assembler = asm_.Assembler.init(allocator);
    defer assembler.deinit();
    const program = try assembler.assemble(source);
    defer allocator.free(program);

    for (program, 0..) |inst, i| {
        std.debug.print("{d}: {s} {d} {d} {d} {d}\n", .{i, @tagName(inst.op), inst.args[0].val, inst.args[1].val, inst.args[2].val, inst.args[3].val});
    }
}
