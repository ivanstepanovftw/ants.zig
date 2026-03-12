const std = @import("std");
const engine = @import("engine.zig");
const maps = @import("maps.zig");
const brain = @import("brain.zig");

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    const allocator = gpa.allocator();

    const world = try allocator.create(engine.World);
    defer allocator.destroy(world);

    var total_delivered: u32 = 0;
    const num_maps = 120;

    std.debug.print("Evaluating Native Zig Brain...\n", .{});
    var timer = try std.time.Timer.start();

    for (0..num_maps) |seed| {
        world.initAt(seed);
        // Генерируем карту (например, открытую)
        maps.generate(world, .open, seed);

        for (0..engine.MAX_TICKS) |_| {
            world.stepNative(brain.fastForager);
        }
        total_delivered += world.food_in_nest;
    }

    const elapsed_ns = timer.read();
    const elapsed_ms = @as(f32, @floatFromInt(elapsed_ns)) / 1_000_000.0;
    std.debug.print("Total food collected across {d} maps: {d}\n", .{ num_maps, total_delivered });
    std.debug.print("Time elapsed: {d:.2} ms\n", .{elapsed_ms});
}
