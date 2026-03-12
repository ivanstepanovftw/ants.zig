const std = @import("std");

/// Тип функции для нативного мозга муравья.
/// Принимает указатель на мир и на конкретного муравья.
pub const NativeBrainFn = *const fn (world: *World, ant: *Ant) void;

const PERMUTATIONS = [24][4]u8{
    .{ 1, 2, 3, 4 }, .{ 1, 2, 4, 3 }, .{ 1, 3, 2, 4 }, .{ 1, 3, 4, 2 }, .{ 1, 4, 2, 3 }, .{ 1, 4, 3, 2 },
    .{ 2, 1, 3, 4 }, .{ 2, 1, 4, 3 }, .{ 2, 3, 1, 4 }, .{ 2, 3, 4, 1 }, .{ 2, 4, 1, 3 }, .{ 2, 4, 3, 1 },
    .{ 3, 1, 2, 4 }, .{ 3, 1, 4, 2 }, .{ 3, 2, 1, 4 }, .{ 3, 2, 4, 1 }, .{ 3, 4, 1, 2 }, .{ 3, 4, 2, 1 },
    .{ 4, 1, 2, 3 }, .{ 4, 1, 3, 2 }, .{ 4, 2, 1, 3 }, .{ 4, 2, 3, 1 }, .{ 4, 3, 1, 2 }, .{ 4, 3, 2, 1 },
};

pub const GRID_SIZE = 128;
pub const NUM_ANTS = 200;
pub const MAX_TICKS = 2000;
pub const MAX_OPS_PER_TICK = 64;
pub const NUM_REGISTERS = 8;
pub const NUM_PHEROMONE_CHANNELS = 4;
pub const PHEROMONE_DECAY = 0.97;
pub const SENSE_RANGE = 1;
pub const CH_RED = 0;
pub const CH_BLUE = 1;
pub const CH_GREEN = 2;
pub const CH_YELLOW = 3;

pub const CellType = enum(u8) {
    EMPTY = 0,
    WALL = 1,
    FOOD = 2,
    NEST = 3,
};

pub const SenseTarget = enum(u8) {
    EMPTY = 0,
    WALL = 1,
    FOOD = 2,
    NEST = 3,
    ANT = 4,
};

pub const Opcode = enum(u8) {
    SENSE = 0,
    SMELL = 1,
    SNIFF = 2,
    PROBE = 3,
    CARRYING = 4,
    SET = 5,
    ADD = 6,
    SUB = 7,
    MOD = 8,
    MUL = 9,
    DIV = 10,
    AND = 11,
    OR = 12,
    XOR = 13,
    LSHIFT = 14,
    RSHIFT = 15,
    RANDOM = 16,
    MARK = 17,
    JMP = 18,
    CALL = 19,
    JEQ = 20,
    JNE = 21,
    JGT = 22,
    JLT = 23,
    MOVE = 24,
    PICKUP = 25,
    DROP = 26,
    ID = 27,
    NOP = 28,
    TAG = 29,
};

pub const DIR_DX = [_]i32{ 0, 0, 1, 0, -1, 0, 0 }; // 0:None, 1:N, 2:E, 3:S, 4:W, 5:HERE, 6:RANDOM
pub const DIR_DY = [_]i32{ 0, -1, 0, 1, 0, 0, 0 };

pub const Operand = struct {
    val: i32 = 0,
    is_reg: bool = false,
};

pub const Inst = struct {
    op: Opcode,
    args: [4]Operand,
};

pub noinline fn getVal(ant: *Ant, arg: Operand) i32 {
    if (arg.is_reg) {
        const reg_idx = @as(usize, @bitCast(@as(isize, arg.val))) % NUM_REGISTERS;
        return ant.regs[reg_idx];
    }
    return arg.val;
}

pub const Cell = struct {
    ctype: CellType = .EMPTY,
    food: u8 = 0,
};

pub const Ant = struct {
    id: u32,
    x: u8,
    y: u8,
    regs: [NUM_REGISTERS]i32 = .{0} ** NUM_REGISTERS,
    pc: u32 = 0,
    carrying: bool = false,
    tag: u8 = 0,
};

pub const World = struct {
    grid: [GRID_SIZE][GRID_SIZE]Cell,
    phero: [GRID_SIZE][GRID_SIZE][NUM_PHEROMONE_CHANNELS]f32,
    ants: [NUM_ANTS]Ant,
    rng: std.Random.DefaultPrng,
    tick: u32 = 0,
    food_in_nest: u32 = 0,
    food_total: u32 = 0,

    pub noinline fn initAt(self: *World, seed: u64) void {
        self.rng = .init(seed);
        self.tick = 0;
        self.food_in_nest = 0;
        self.food_total = 0;

        const flat_grid: *[GRID_SIZE * GRID_SIZE]Cell = @ptrCast(&self.grid);
        @memset(flat_grid, Cell{});

        const flat_phero: *[GRID_SIZE * GRID_SIZE * NUM_PHEROMONE_CHANNELS]f32 = @ptrCast(&self.phero);
        @memset(flat_phero, 0.0);
    }

    pub noinline fn spawnAnts(self: *World, nest_x: u8, nest_y: u8) void {
        for (&self.ants, 0..) |*ant, i| {
            ant.* = Ant{
                .id = @intCast(i),
                .x = nest_x,
                .y = nest_y,
            };
        }
    }

    pub noinline fn opSense(self: *World, ant: *Ant, inst: *const Inst) void {
        const target_val = getVal(ant, inst.args[0]);
        const dest_reg = @as(usize, @intCast(@mod(inst.args[1].val, 8)));

        const rand_idx = self.rng.random().intRangeLessThan(u8, 0, 24);
        const dirs = PERMUTATIONS[rand_idx];

        ant.regs[dest_reg] = 0;
        for (dirs) |d| {
            const nx = @as(i32, ant.x) + DIR_DX[d];
            const ny = @as(i32, ant.y) + DIR_DY[d];
            if (nx >= 0 and nx < GRID_SIZE and ny >= 0 and ny < GRID_SIZE) {
                const ux = @as(usize, @intCast(nx));
                const uy = @as(usize, @intCast(ny));
                var matches = false;
                switch (target_val) {
                    0 => if (self.grid[uy][ux].ctype == .EMPTY) {
                        matches = true;
                    },
                    1 => if (self.grid[uy][ux].ctype == .WALL) {
                        matches = true;
                    },
                    2 => if (self.grid[uy][ux].ctype == .FOOD) {
                        matches = true;
                    },
                    3 => if (self.grid[uy][ux].ctype == .NEST) {
                        matches = true;
                    },
                    4 => {
                        for (&self.ants) |*other| {
                            if (other.id != ant.id and other.x == ux and other.y == uy) {
                                matches = true;
                                break;
                            }
                        }
                    },
                    else => {},
                }
                if (matches) {
                    ant.regs[dest_reg] = d;
                    break;
                }
            }
        }
    }

    pub noinline fn opSmell(self: *World, ant: *Ant, inst: *const Inst) void {
        const channel = @as(usize, @intCast(@mod(getVal(ant, inst.args[0]), NUM_PHEROMONE_CHANNELS)));
        const dest_reg = @as(usize, @intCast(@mod(inst.args[1].val, 8)));

        const rand_idx = self.rng.random().intRangeLessThan(u8, 0, 24);
        const dirs = PERMUTATIONS[rand_idx];

        var max_v: f32 = 0;
        var best_d: i32 = 0;
        for (dirs) |d| {
            const nx = @as(i32, ant.x) + DIR_DX[d];
            const ny = @as(i32, ant.y) + DIR_DY[d];
            if (nx >= 0 and nx < GRID_SIZE and ny >= 0 and ny < GRID_SIZE) {
                const v = self.phero[@as(usize, @intCast(ny))][@as(usize, @intCast(nx))][channel];
                if (v > max_v) {
                    max_v = v;
                    best_d = d;
                }
            }
        }
        ant.regs[dest_reg] = best_d;
    }

    pub noinline fn opSniff(self: *World, ant: *Ant, inst: *const Inst) void {
        const channel = @as(usize, @intCast(@mod(getVal(ant, inst.args[0]), NUM_PHEROMONE_CHANNELS)));
        var dir = getVal(ant, inst.args[1]);
        if (dir == 6) dir = self.rng.random().intRangeAtMost(i32, 1, 4);
        const dest_reg = @as(usize, @intCast(@mod(inst.args[2].val, 8)));

        if (dir >= 0 and dir <= 5) {
            const nx = @as(i32, ant.x) + DIR_DX[@as(usize, @intCast(dir))];
            const ny = @as(i32, ant.y) + DIR_DY[@as(usize, @intCast(dir))];
            if (nx >= 0 and nx < GRID_SIZE and ny >= 0 and ny < GRID_SIZE) {
                ant.regs[dest_reg] = @as(i32, @intFromFloat(std.math.clamp(self.phero[@as(usize, @intCast(ny))][@as(usize, @intCast(nx))][channel], 0, 255)));
            } else {
                ant.regs[dest_reg] = 0;
            }
        } else {
            ant.regs[dest_reg] = 0;
        }
    }

    pub noinline fn opProbe(self: *World, ant: *Ant, inst: *const Inst) void {
        var dir = getVal(ant, inst.args[0]);
        if (dir == 6) dir = self.rng.random().intRangeAtMost(i32, 1, 4);
        const dest_reg = @as(usize, @intCast(@mod(inst.args[1].val, 8)));

        if (dir >= 0 and dir <= 5) {
            const nx = @as(i32, ant.x) + DIR_DX[@as(usize, @intCast(dir))];
            const ny = @as(i32, ant.y) + DIR_DY[@as(usize, @intCast(dir))];
            if (nx >= 0 and nx < GRID_SIZE and ny >= 0 and ny < GRID_SIZE) {
                ant.regs[dest_reg] = @intFromEnum(self.grid[@as(usize, @intCast(ny))][@as(usize, @intCast(nx))].ctype);
            } else {
                ant.regs[dest_reg] = @intFromEnum(CellType.WALL);
            }
        } else {
            ant.regs[dest_reg] = @intFromEnum(CellType.WALL);
        }
    }

    pub noinline fn opMisc(self: *World, ant: *Ant, inst: *const Inst) void {
        _ = self;
        switch (inst.op) {
            .CARRYING => ant.regs[@as(usize, @intCast(@mod(inst.args[0].val, 8)))] = if (ant.carrying) 1 else 0,
            .ID => ant.regs[@as(usize, @intCast(@mod(inst.args[0].val, 8)))] = @as(i32, @intCast(ant.id)),
            .TAG => ant.tag = @as(u8, @intCast(getVal(ant, inst.args[0]) & 255)),
            else => unreachable,
        }
    }

    pub noinline fn opAlu(self: *World, ant: *Ant, inst: *const Inst) void {
        switch (inst.op) {
            .SET => ant.regs[@as(usize, @intCast(@mod(inst.args[0].val, 8)))] = getVal(ant, inst.args[1]),
            .ADD => ant.regs[@as(usize, @intCast(@mod(inst.args[0].val, 8)))] +%= getVal(ant, inst.args[1]),
            .SUB => ant.regs[@as(usize, @intCast(@mod(inst.args[0].val, 8)))] -%= getVal(ant, inst.args[1]),
            .MOD => {
                const right_val = getVal(ant, inst.args[1]);
                if (right_val != 0) {
                    const r_idx = @as(usize, @intCast(@mod(inst.args[0].val, 8)));
                    const v = @rem(ant.regs[r_idx], right_val);
                    ant.regs[r_idx] = if (v < 0) v + @as(i32, @intCast(@abs(right_val))) else v;
                }
            },
            .MUL => ant.regs[@as(usize, @intCast(@mod(inst.args[0].val, 8)))] *%= getVal(ant, inst.args[1]),
            .DIV => {
                const right_val = getVal(ant, inst.args[1]);
                if (right_val != 0) {
                    const r_idx = @as(usize, @intCast(@mod(inst.args[0].val, 8)));
                    if (ant.regs[r_idx] == std.math.minInt(i32) and right_val == -1) {
                        ant.regs[r_idx] = std.math.maxInt(i32);
                    } else {
                        ant.regs[r_idx] = @divTrunc(ant.regs[r_idx], right_val);
                    }
                }
            },
            .AND => ant.regs[@as(usize, @intCast(@mod(inst.args[0].val, 8)))] &= getVal(ant, inst.args[1]),
            .OR => ant.regs[@as(usize, @intCast(@mod(inst.args[0].val, 8)))] |= getVal(ant, inst.args[1]),
            .XOR => ant.regs[@as(usize, @intCast(@mod(inst.args[0].val, 8)))] ^= getVal(ant, inst.args[1]),
            .LSHIFT => {
                const right_val = getVal(ant, inst.args[1]);
                const r_idx = @as(usize, @intCast(@mod(inst.args[0].val, 8)));
                ant.regs[r_idx] = @as(i32, @bitCast(@as(u32, @bitCast(ant.regs[r_idx])) << @as(u5, @intCast(right_val & 0x1F))));
            },
            .RSHIFT => {
                const right_val = getVal(ant, inst.args[1]);
                const r_idx = @as(usize, @intCast(@mod(inst.args[0].val, 8)));
                ant.regs[r_idx] = ant.regs[r_idx] >> @as(u5, @intCast(right_val & 0x1F));
            },
            .RANDOM => {
                const right_val = getVal(ant, inst.args[1]);
                const r_idx = @as(usize, @intCast(@mod(inst.args[0].val, 8)));
                if (right_val > 0) {
                    ant.regs[r_idx] = self.rng.random().intRangeLessThan(i32, 0, right_val);
                } else {
                    ant.regs[r_idx] = 0;
                }
            },
            else => unreachable,
        }
    }

    pub noinline fn opMark(self: *World, ant: *Ant, inst: *const Inst) void {
        const channel = @as(usize, @intCast(@mod(getVal(ant, inst.args[0]), NUM_PHEROMONE_CHANNELS)));
        const val = @as(f32, @floatFromInt(getVal(ant, inst.args[1])));
        self.phero[ant.y][ant.x][channel] = std.math.clamp(self.phero[ant.y][ant.x][channel] + val, 0, 255);
    }

    pub noinline fn opJump(self: *World, ant: *Ant, inst: *const Inst, prog_len: usize) void {
        _ = self;
        switch (inst.op) {
            .JMP => {
                const target = getVal(ant, inst.args[0]);
                if (target >= 0) {
                    ant.pc = @as(u32, @intCast(@mod(target, @as(i32, @intCast(prog_len)))));
                }
            },
            .CALL => {
                const r_idx = @as(usize, @intCast(@mod(inst.args[0].val, 8)));
                ant.regs[r_idx] = @as(i32, @intCast(ant.pc));
                const target = getVal(ant, inst.args[1]);
                if (target >= 0) {
                    ant.pc = @as(u32, @intCast(@mod(target, @as(i32, @intCast(prog_len)))));
                }
            },
            .JEQ => {
                if (getVal(ant, inst.args[0]) == getVal(ant, inst.args[1])) {
                    const target = getVal(ant, inst.args[2]);
                    if (target >= 0) ant.pc = @as(u32, @intCast(@mod(target, @as(i32, @intCast(prog_len)))));
                }
            },
            .JNE => {
                if (getVal(ant, inst.args[0]) != getVal(ant, inst.args[1])) {
                    const target = getVal(ant, inst.args[2]);
                    if (target >= 0) ant.pc = @as(u32, @intCast(@mod(target, @as(i32, @intCast(prog_len)))));
                }
            },
            .JGT => {
                if (getVal(ant, inst.args[0]) > getVal(ant, inst.args[1])) {
                    const target = getVal(ant, inst.args[2]);
                    if (target >= 0) ant.pc = @as(u32, @intCast(@mod(target, @as(i32, @intCast(prog_len)))));
                }
            },
            .JLT => {
                if (getVal(ant, inst.args[0]) < getVal(ant, inst.args[1])) {
                    const target = getVal(ant, inst.args[2]);
                    if (target >= 0) ant.pc = @as(u32, @intCast(@mod(target, @as(i32, @intCast(prog_len)))));
                }
            },
            else => unreachable,
        }
    }

    pub noinline fn opMove(self: *World, ant: *Ant, inst: *const Inst) bool {
        var dir = getVal(ant, inst.args[0]);
        if (dir == 6) dir = self.rng.random().intRangeAtMost(i32, 1, 4);
        if (dir >= 1 and dir <= 4) {
            const nx = @as(i32, ant.x) + DIR_DX[@as(usize, @intCast(dir))];
            const ny = @as(i32, ant.y) + DIR_DY[@as(usize, @intCast(dir))];
            if (nx >= 0 and nx < GRID_SIZE and ny >= 0 and ny < GRID_SIZE) {
                if (self.grid[@as(usize, @intCast(ny))][@as(usize, @intCast(nx))].ctype != .WALL) {
                    ant.x = @as(u8, @intCast(nx));
                    ant.y = @as(u8, @intCast(ny));
                }
            }
        }
        return true;
    }

    pub noinline fn opItem(self: *World, ant: *Ant, inst: *const Inst) bool {
        switch (inst.op) {
            .PICKUP => {
                if (!ant.carrying and self.grid[ant.y][ant.x].ctype == .FOOD) {
                    if (self.grid[ant.y][ant.x].food > 0) {
                        self.grid[ant.y][ant.x].food -= 1;
                        if (self.grid[ant.y][ant.x].food == 0) {
                            self.grid[ant.y][ant.x].ctype = .EMPTY;
                        }
                        ant.carrying = true;
                    }
                }
            },
            .DROP => {
                if (ant.carrying) {
                    if (self.grid[ant.y][ant.x].ctype == .NEST) {
                        self.food_in_nest += 1;
                    } else {
                        self.grid[ant.y][ant.x].ctype = .FOOD;
                        self.grid[ant.y][ant.x].food += 1;
                    }
                    ant.carrying = false;
                }
            },
            else => unreachable,
        }
        return true;
    }

    pub noinline fn decayPheromones(self: *World) void {
        const flat_phero: *[GRID_SIZE * GRID_SIZE * NUM_PHEROMONE_CHANNELS]f32 = @ptrCast(&self.phero);
        for (flat_phero) |*p| {
            // p.* *= PHEROMONE_DECAY;
            p.* -= 1.0;
            if (p.* < 0.1) p.* = 0;
        }
    }

    pub noinline fn step(self: *World, program: []const Inst) void {
        if (program.len == 0) {
            self.tick += 1;
            return;
        }

        for (&self.ants) |*ant| {
            var ops: u32 = 0;
            var moved_or_interacted = false;

            while (ops < MAX_OPS_PER_TICK and !moved_or_interacted) : (ops += 1) {
                if (ant.pc >= program.len) ant.pc = 0;

                // Load by pointer to avoid expensive 36-byte memcpy
                const inst = &program[ant.pc];
                ant.pc += 1;

                switch (inst.op) {
                    .SENSE => self.opSense(ant, inst),
                    .SMELL => self.opSmell(ant, inst),
                    .SNIFF => self.opSniff(ant, inst),
                    .PROBE => self.opProbe(ant, inst),
                    .CARRYING, .ID, .TAG => self.opMisc(ant, inst),
                    .SET, .ADD, .SUB, .MOD, .MUL, .DIV, .AND, .OR, .XOR, .LSHIFT, .RSHIFT, .RANDOM => self.opAlu(ant, inst),
                    .MARK => self.opMark(ant, inst),
                    .JMP, .CALL, .JEQ, .JNE, .JGT, .JLT => self.opJump(ant, inst, program.len),
                    .MOVE => moved_or_interacted = self.opMove(ant, inst),
                    .PICKUP, .DROP => moved_or_interacted = self.opItem(ant, inst),
                    .NOP => {},
                }
            }
        }

        self.decayPheromones();
        self.tick += 1;
    }

    /// Версия шага симуляции, использующая нативный Zig код вместо байт-кода
    pub fn stepNative(self: *World, brain: NativeBrainFn) void {
        for (&self.ants) |*ant| {
            // В нативном режиме мы не можем жестко ограничить количество "операций",
            // так как это чистый машинный код, но мы предполагаем, что мозг
            // сам вызывает одно из действий (MOVE, PICKUP, DROP), которые
            // логически завершают его ход.
            brain(self, ant);
        }
        self.decayPheromones();
        self.tick += 1;
    }

    // --- API для нативного Zig-мозга (Обертки над существующими op-методами) ---

    pub fn move(self: *World, ant: *Ant, dir: i32) void {
        const inst = Inst{ .op = .MOVE, .args = .{ .{ .val = dir }, .{}, .{}, .{} } };
        _ = self.opMove(ant, &inst);
    }

    pub fn pickup(self: *World, ant: *Ant) void {
        const inst = Inst{ .op = .PICKUP, .args = .{ .{}, .{}, .{}, .{} } };
        _ = self.opItem(ant, &inst);
    }

    pub fn drop(self: *World, ant: *Ant) void {
        const inst = Inst{ .op = .DROP, .args = .{ .{}, .{}, .{}, .{} } };
        _ = self.opItem(ant, &inst);
    }

    pub fn mark(self: *World, ant: *Ant, channel: i32, amount: i32) void {
        const inst = Inst{ .op = .MARK, .args = .{ .{ .val = channel }, .{ .val = amount }, .{}, .{} } };
        self.opMark(ant, &inst);
    }

    pub fn sense(self: *World, ant: *Ant, target: SenseTarget) i32 {
        // Используем временный регистр r0 для возврата значения
        const inst = Inst{ .op = .SENSE, .args = .{ .{ .val = @intFromEnum(target) }, .{ .val = 0, .is_reg = false }, .{}, .{} } };
        self.opSense(ant, &inst);
        return ant.regs[0];
    }

    pub fn smell(self: *World, ant: *Ant, channel: i32) i32 {
        const inst = Inst{ .op = .SMELL, .args = .{ .{ .val = channel }, .{ .val = 0, .is_reg = false }, .{}, .{} } };
        self.opSmell(ant, &inst);
        return ant.regs[0];
    }

    pub fn sniff(self: *World, ant: *Ant, channel: i32, dir: i32) i32 {
        const inst = Inst{ .op = .SNIFF, .args = .{ .{ .val = channel }, .{ .val = dir }, .{ .val = 0, .is_reg = false }, .{} } };
        self.opSniff(ant, &inst);
        return ant.regs[0];
    }
};
