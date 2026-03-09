const std = @import("std");
const engine = @import("engine.zig");
const maps = @import("maps.zig");
const clap = @import("clap");

const NUM_MAP_TYPES = 12;
const SEEDS_PER_TYPE = 10;
const TOTAL_MAPS = NUM_MAP_TYPES * SEEDS_PER_TYPE;

const params = clap.parseParamsComptime(
    \\-h, --help                Display this help and exit.
    \\-i, --iterations <usize>  An option parameter.
    \\
);

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    const allocator = gpa.allocator();
    defer if (gpa.deinit() != .ok) @panic("leak");

    var diag = clap.Diagnostic{};
    var res = clap.parse(clap.Help, &params, clap.parsers.default, .{
        .diagnostic = &diag,
        .allocator = allocator,
    }) catch |err| {
        // Report useful error and exit.
        std.debug.print("Error parsing arguments: {}\n", .{err});
        return err;
    };
    defer res.deinit();

    // var prng = std.Random.DefaultPrng.init(@as(u64, @intCast(std.time.timestamp())));
    var prng = std.Random.DefaultPrng.init(0);
    const rand = prng.random();

    var best_score: f32 = 0;
    var best_program = try allocator.alloc(engine.Inst, 32);
    defer allocator.free(best_program);

    std.debug.print("Starting Random Search for optimal Ant Brain...\n", .{});
    var timer = try std.time.Timer.start();
    const num_iterations = res.args.iterations orelse 1;

    var iteration: u32 = 0;
    while (iteration < num_iterations) : (iteration += 1) {
        if (iteration % 10 == 0) std.debug.print("Iteration {d}...\n", .{iteration});
        const prog_len = rand.intRangeAtMost(u32, 4, 32);
        const current_program = try allocator.alloc(engine.Inst, prog_len);
        defer allocator.free(current_program);

        // Generate random program
        for (current_program) |*inst| {
            inst.op = @as(engine.Opcode, @enumFromInt(rand.intRangeLessThan(u8, 0, 30)));
            for (0..4) |i| {
                inst.args[i] = engine.Operand{ .val = rand.intRangeAtMost(i32, -10, 32), .is_reg = false }; // Random-ish args
            }
            // Some sanity clamping for registers
            if (isRegOp(inst.op)) {
                inst.args[0].val = @mod(inst.args[0].val, 8);
                if (inst.args[0].val < 0) inst.args[0].val += 8;
                inst.args[0].is_reg = true;
            }
        }

        const world = try allocator.create(engine.World);
        defer allocator.destroy(world);

        const score = runEvaluation(world, current_program);
        if (score > best_score) {
            best_score = score;
            if (best_program.len != current_program.len) {
                best_program = try allocator.realloc(best_program, current_program.len);
            }
            @memcpy(best_program, current_program);
            std.debug.print("Iter {d}: New Best Score: {d:.2} (Prog Len: {d})\n", .{ iteration, best_score, prog_len });
        }

        if (iteration % 100 == 0) {
            std.debug.print("Iteration {d}...\n", .{iteration});
        }
    }

    const duration = timer.read();
    std.debug.print("{d} iterations took: {d} ms\n", .{num_iterations, duration / std.time.ns_per_ms});

    if (best_score > 0) {
        std.debug.print("\nSearch complete. Best score: {d:.2}\n", .{best_score});
        std.debug.print("Best program:\n", .{});
        for (best_program, 0..) |inst, i| {
            std.debug.print("{d}: {t} {d} {d} {d} {d}\n", .{ i, inst.op, inst.args[0].val, inst.args[1].val, inst.args[2].val, inst.args[3].val });
        }
    }
}

fn runEvaluation(world: *engine.World, program: []const engine.Inst) f32 {
    var total_ratio: f32 = 0;
    const map_types = std.meta.tags(maps.MapType);

    for (map_types, 0..) |mtype, type_idx| {
        for (0..SEEDS_PER_TYPE) |seed_idx| {
            const seed = @as(u64, type_idx * 10 + seed_idx);
            world.initAt(seed);
            maps.generate(world, mtype, seed);

            var t: u32 = 0;
            while (t < engine.MAX_TICKS) : (t += 1) {
                world.step(program);
            }
            if (world.food_total > 0) {
                total_ratio += @as(f32, @floatFromInt(world.food_in_nest)) / @as(f32, @floatFromInt(world.food_total));
            }
        }
    }

    return (total_ratio / @as(f32, @floatFromInt(TOTAL_MAPS))) * 1000.0;
}

fn isRegOp(op: engine.Opcode) bool {
    return switch (op) {
        .SET, .ADD, .SUB, .MOD, .MUL, .DIV, .AND, .OR, .XOR, .LSHIFT, .RSHIFT, .RANDOM, .ID, .CARRYING, .SENSE, .SNIFF, .PROBE => true,
        else => false,
    };
}
