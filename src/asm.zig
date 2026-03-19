const std = @import("std");
const engine = @import("engine.zig");

pub const Assembler = struct {
    allocator: std.mem.Allocator,
    labels: std.StringHashMap(u32),
    aliases: std.StringHashMap(engine.Operand),
    constants: std.StringHashMap(engine.Operand),

    pub fn init(allocator: std.mem.Allocator) Assembler {
        var self: Assembler = .{
            .allocator = allocator,
            .labels = .init(allocator),
            .aliases = .init(allocator),
            .constants = .init(allocator),
        };
        // Default constants/registers
        for (0..8) |i| {
            var buf: [4]u8 = undefined;
            const r_name = std.fmt.bufPrint(&buf, "r{d}", .{i}) catch unreachable;
            self.aliases.put(allocator.dupe(u8, r_name) catch unreachable, engine.Operand{ .val = @as(i32, @intCast(i)), .is_reg = true }) catch unreachable;
        }
        const defaults = [_]struct { []const u8, i32 }{
            .{ "EMPTY", 0 },  .{ "WALL", 1 },    .{ "FOOD", 2 },     .{ "NEST", 3 },      .{ "ANT", 4 },
            .{ "CH_RED", 0 }, .{ "CH_BLUE", 1 }, .{ "CH_GREEN", 2 }, .{ "CH_YELLOW", 3 },
        };
        for (defaults) |d| {
            self.constants.put(allocator.dupe(u8, d[0]) catch unreachable, engine.Operand{ .val = d[1], .is_reg = false }) catch unreachable;
        }

        return self;
    }

    pub fn deinit(self: *Assembler) void {
        var it_l = self.labels.keyIterator();
        while (it_l.next()) |k| self.allocator.free(k.*);
        self.labels.deinit();

        var it_a = self.aliases.keyIterator();
        while (it_a.next()) |k| self.allocator.free(k.*);
        self.aliases.deinit();

        var it_c = self.constants.keyIterator();
        while (it_c.next()) |k| self.allocator.free(k.*);
        self.constants.deinit();
    }

    pub fn assemble(self: *Assembler, source: []const u8) ![]engine.Inst {
        var instructions = std.ArrayList(engine.Inst).empty;
        defer instructions.deinit(self.allocator);

        // Pass -1: Check for main
        var main_found = false;
        var main_at_top = false;
        {
            var lines = std.mem.splitScalar(u8, source, '\n');
            var first_instr = true;
            while (lines.next()) |line| {
                var trimmed = std.mem.trim(u8, line, " \t\r\n");
                if (trimmed.len == 0 or trimmed[0] == ';') continue;
                if (std.mem.indexOf(u8, trimmed, ";")) |idx| trimmed = trimmed[0..idx];
                trimmed = std.mem.trim(u8, trimmed, " \t\r\n");
                if (trimmed.len == 0) continue;

                if (std.mem.startsWith(u8, trimmed, ".")) continue;

                if (std.mem.indexOf(u8, trimmed, ":")) |idx| {
                    const label = trimmed[0..idx];
                    if (std.mem.eql(u8, label, "main")) {
                        main_found = true;
                        if (first_instr) main_at_top = true;
                    }
                    const rest = std.mem.trim(u8, trimmed[idx + 1 ..], " \t");
                    if (rest.len == 0) continue;
                }
                first_instr = false;
            }
        }

        const offset: u32 = if (main_found and !main_at_top) 1 else 0;

        // Pass 0: Directives, Labels, Constants
        var lines = std.mem.splitScalar(u8, source, '\n');
        var pc: u32 = 0;
        while (lines.next()) |line| {
            var trimmed = std.mem.trim(u8, line, " \t\r\n");
            if (trimmed.len == 0 or trimmed[0] == ';') continue;
            if (std.mem.indexOf(u8, trimmed, ";")) |idx| trimmed = trimmed[0..idx];
            trimmed = std.mem.trim(u8, trimmed, " \t\r\n");
            if (trimmed.len == 0) continue;

            if (std.mem.startsWith(u8, trimmed, ".")) {
                var parts = std.mem.tokenizeAny(u8, trimmed, " \t");
                const directive = parts.next().?;
                if (std.mem.eql(u8, directive, ".alias") or std.mem.eql(u8, directive, ".const")) {
                    const name = parts.next() orelse continue;
                    const val_str = parts.next() orelse continue;
                    const val = self.resolveVal(val_str) catch |err| {
                        std.debug.print("Error resolving directive value '{s}': {}\n", .{ val_str, err });
                        return err;
                    };
                    try self.aliases.put(try self.allocator.dupe(u8, name), val);
                } else if (std.mem.eql(u8, directive, ".tag")) {
                    const val_str = parts.next() orelse continue;
                    const name = parts.next() orelse continue;
                    const val = self.resolveVal(val_str) catch |err| {
                        std.debug.print("Error resolving tag value '{s}': {}\n", .{ val_str, err });
                        return err;
                    };
                    try self.aliases.put(try self.allocator.dupe(u8, name), val);
                }
                continue;
            }

            if (std.mem.indexOf(u8, trimmed, ":")) |idx| {
                const label = trimmed[0..idx];
                try self.labels.put(try self.allocator.dupe(u8, label), pc + offset);
                const rest = std.mem.trim(u8, trimmed[idx + 1 ..], " \t");
                if (rest.len == 0) continue;
            }
            pc += 1;
        }

        if (main_found and !main_at_top) {
            try instructions.append(self.allocator, engine.Inst{ .op = .JMP, .args = .{ engine.Operand{ .val = @as(i32, @intCast(self.labels.get("main").?)) }, engine.Operand{}, engine.Operand{}, engine.Operand{} } });
        }

        // Pass 1: Opcodes
        lines = std.mem.splitScalar(u8, source, '\n');
        while (lines.next()) |line| {
            var trimmed = std.mem.trim(u8, line, " \t\r\n");
            if (trimmed.len == 0 or trimmed[0] == ';' or std.mem.startsWith(u8, trimmed, ".")) continue;
            if (std.mem.indexOf(u8, trimmed, ";")) |idx| trimmed = trimmed[0..idx];
            trimmed = std.mem.trim(u8, trimmed, " \t\r\n");
            if (trimmed.len == 0) continue;

            if (std.mem.indexOf(u8, trimmed, ":")) |idx| {
                trimmed = std.mem.trim(u8, trimmed[idx + 1 ..], " \t");
                if (trimmed.len == 0) continue;
            }

            var parts = std.mem.tokenizeAny(u8, trimmed, " \t,");
            const op_name = parts.next() orelse continue;

            // Convert opcode to uppercase to support lowercase instructions (e.g., jne -> JNE)
            var op_name_upper: [32]u8 = undefined;
            const op_len = @min(op_name.len, op_name_upper.len);
            for (op_name[0..op_len], 0..) |c, i| {
                op_name_upper[i] = std.ascii.toUpper(c);
            }
            const op_name_lookup = op_name_upper[0..op_len];

            const op = std.meta.stringToEnum(engine.Opcode, op_name_lookup) orelse {
                std.debug.print("Unknown opcode: {s}\n", .{op_name});
                return error.UnknownOpcode;
            };

            var inst = engine.Inst{ .op = op, .args = .{engine.Operand{}} ** 4 };
            var args = std.ArrayList([]const u8).empty;
            defer args.deinit(self.allocator);
            while (parts.next()) |arg| try args.append(self.allocator, arg);

            switch (op) {
                .SENSE, .SMELL => {
                    inst.args[0] = self.resolveVal(args.items[0]) catch |err| {
                        std.debug.print("Error resolving arg 0 for {s}: '{s}' - {}\n", .{ @tagName(op), args.items[0], err });
                        return err;
                    };
                    inst.args[1] = if (args.items.len > 1) self.resolveVal(args.items[1]) catch |err| {
                        std.debug.print("Error resolving arg 1 for {s}: '{s}' - {}\n", .{ @tagName(op), args.items[1], err });
                        return err;
                    } else engine.Operand{};
                },
                .SNIFF => {
                    inst.args[0] = self.resolveVal(args.items[0]) catch |err| {
                        std.debug.print("Error resolving arg 0 for SNIFF: '{s}' - {}\n", .{ args.items[0], err });
                        return err;
                    };
                    inst.args[1] = self.resolveVal(args.items[1]) catch |err| {
                        std.debug.print("Error resolving arg 1 for SNIFF: '{s}' - {}\n", .{ args.items[1], err });
                        return err;
                    };
                    inst.args[2] = if (args.items.len > 2) self.resolveVal(args.items[2]) catch |err| {
                        std.debug.print("Error resolving arg 2 for SNIFF: '{s}' - {}\n", .{ args.items[2], err });
                        return err;
                    } else engine.Operand{};
                },
                .JMP => {
                    const target = args.items[0];
                    inst.args[0] = self.resolveVal(target) catch |err| {
                        std.debug.print("Error resolving JMP target: '{s}' - {}\n", .{ target, err });
                        return err;
                    };
                },
                else => {
                    for (args.items, 0..) |arg, i| {
                        if (i < 4) inst.args[i] = self.resolveVal(arg) catch |err| {
                            std.debug.print("Error resolving arg {d} for {s}: '{s}' - {}\n", .{ i, @tagName(op), arg, err });
                            return err;
                        };
                    }
                },
            }
            try instructions.append(self.allocator, inst);
        }
        return instructions.toOwnedSlice(self.allocator);
    }

    fn isRegister(self: *Assembler, s: []const u8) bool {
        _ = self;
        if (s.len < 2 or s[0] != 'r') return false;
        _ = std.fmt.parseInt(u8, s[1..], 10) catch return false;
        return true;
    }

    fn resolveVal(self: *Assembler, s: []const u8) !engine.Operand {
        if (std.mem.eql(u8, s, "N") or std.mem.eql(u8, s, "NORTH")) return engine.Operand{ .val = 1, .is_reg = false };
        if (std.mem.eql(u8, s, "E") or std.mem.eql(u8, s, "EAST")) return engine.Operand{ .val = 2, .is_reg = false };
        if (std.mem.eql(u8, s, "S") or std.mem.eql(u8, s, "SOUTH")) return engine.Operand{ .val = 3, .is_reg = false };
        if (std.mem.eql(u8, s, "W") or std.mem.eql(u8, s, "WEST")) return engine.Operand{ .val = 4, .is_reg = false };
        if (std.mem.eql(u8, s, "HERE")) return engine.Operand{ .val = 5, .is_reg = false };
        if (std.mem.eql(u8, s, "RANDOM")) return engine.Operand{ .val = 6, .is_reg = false };

        if (self.constants.get(s)) |v| return v;
        if (self.aliases.get(s)) |v| return v;
        if (self.labels.get(s)) |v| return engine.Operand{ .val = @as(i32, @intCast(v)), .is_reg = false };

        if (s.len >= 2 and s[0] == 'r') {
            const v = std.fmt.parseInt(i32, s[1..], 10) catch return error.UnresolvedSymbol;
            return engine.Operand{ .val = v, .is_reg = true };
        }

        const parsed = std.fmt.parseInt(i32, s, 0) catch {
            return error.UnresolvedSymbol;
        };
        return engine.Operand{ .val = parsed, .is_reg = false };
    }
};
