const std = @import("std");
const engine = @import("engine.zig");

// Регистры
const DX = 1;
const DY = 2;
const STATE_A = 3;
const STATE_B = 4;

// Теги ролей
const TAG_SCOUT = 0;
const TAG_GATHERER = 1;
const TAG_RETURNER = 2;

pub fn fastForager(world: *engine.World, ant: *engine.Ant) void {
    // 1. ПРИОРИТЕТ: Взаимодействие с текущей клеткой (HERE).
    // В ASM `MOVE` завершает тик. На следующем тике муравей уже стоит на еде/гнезде
    // и вызывает `PICKUP` / `DROP` без предварительного `SENSE`.
    if (!ant.carrying and world.grid[ant.y][ant.x].ctype == .FOOD) {
        world.pickup(ant);
        ant.regs[STATE_A] = 0;
        ant.regs[STATE_B] = 0;
        return; // Тик завершен
    }
    if (ant.carrying and world.grid[ant.y][ant.x].ctype == .NEST) {
        world.drop(ant);
        ant.regs[DX] = 0;
        ant.regs[DY] = 0;
        ant.regs[STATE_A] = 0;
        ant.regs[STATE_B] = 0;
        return; // Тик завершен
    }

    // 2. ЦИКЛ ЛОГИКИ: Эмуляция ассемблерных JMP без потери тика.
    // Если функция возвращает false, значит муравей просто поменял состояние в памяти
    // (отскок от стены, поворот) и мгновенно переходит на следующую итерацию логики.
    var ops: u32 = 0;
    while (ops < 15) : (ops += 1) {
        if (tickLogic(world, ant)) {
            break; // Выполнили MOVE, тик завершен
        }
    }
}

// Возвращает true, если муравей сделал ход (MOVE). False - если просто сменил регистры.
fn tickLogic(world: *engine.World, ant: *engine.Ant) bool {
    // main:
    if (ant.carrying) {
        return logicReturn(world, ant);
    }

    // SENSE FOOD
    const food_dir = world.sense(ant, .FOOD);
    if (food_dir != 0) {
        // grab_food: (Если перемещение успешно, возвращаем true)
        return tryMove(world, ant, food_dir);
    }

    // get_best_sign
    const sign_dir = getBestSign(world, ant);
    if (sign_dir > 0) {
        return roleGatherer(world, ant, sign_dir);
    } else {
        return roleScout(world, ant);
    }
}

// ══════════════════════════════════════════════
// РОЛЬ 1: SCOUT
// ══════════════════════════════════════════════
fn roleScout(world: *engine.World, ant: *engine.Ant) bool {
    ant.tag = TAG_SCOUT;

    // Инициализация стартового вектора
    if (ant.regs[STATE_A] == 0 and ant.regs[STATE_B] == 0) {
        if (ant.regs[DX] == 0 and ant.regs[DY] == 0) {
            const id = ant.id;
            ant.regs[STATE_A] = @as(i32, @intCast(id % 13)) - 6;
            ant.regs[STATE_B] = @as(i32, @intCast((id / 13) % 13)) - 6;
        } else {
            ant.regs[STATE_A] = world.rng.random().intRangeLessThan(i32, 0, 13) - 6;
            ant.regs[STATE_B] = world.rng.random().intRangeLessThan(i32, 0, 13) - 6;
        }
        if (ant.regs[STATE_A] == 0 and ant.regs[STATE_B] == 0) ant.regs[STATE_A] = 1;
    }

    const move_dir = getParticleMove(world, ant);

    // PROBE перед движением
    if (isWall(world, ant, move_dir)) {
        // bounce:
        if (world.rng.random().intRangeLessThan(i32, 0, 4) == 0) {
            ant.regs[STATE_A] = 0;
            ant.regs[STATE_B] = 0;
        } else {
            if (move_dir == 1 or move_dir == 3) {
                ant.regs[STATE_B] *= -1; // bounce_y
            } else {
                ant.regs[STATE_A] *= -1; // bounce_x
            }
        }
        return false; // JMP main (продолжаем в этом же тике)
    } else {
        return tryMove(world, ant, move_dir); // Действие выполнено
    }
}

// ══════════════════════════════════════════════
// РОЛЬ 2: GATHERER
// ══════════════════════════════════════════════
fn roleGatherer(world: *engine.World, ant: *engine.Ant, dir: i32) bool {
    ant.tag = TAG_GATHERER;
    if (tryMove(world, ant, dir)) {
        return true;
    }
    // gatherer_blocked: след уперся в стену
    ant.regs[STATE_A] = 0;
    ant.regs[STATE_B] = 0;
    return false; // JMP main
}

// ══════════════════════════════════════════════
// РОЛЬ 3: RETURNER (Логика возврата)
// ══════════════════════════════════════════════
fn logicReturn(world: *engine.World, ant: *engine.Ant) bool {
    ant.tag = TAG_RETURNER;

    const nest_dir = world.sense(ant, .NEST);
    if (nest_dir != 0) {
        return tryMove(world, ant, nest_dir);
    }

    if (ant.regs[STATE_A] > 0) {
        return wfMode(world, ant);
    } else {
        return returnGreedy(world, ant);
    }
}

fn returnGreedy(world: *engine.World, ant: *engine.Ant) bool {
    const dirs = getHomeDirs(ant);

    if (!isWall(world, ant, dirs.primary)) {
        if (tryMove(world, ant, dirs.primary)) {
            markTrail(world, ant, dirs.primary);
            return true;
        }
    }

    if (dirs.secondary != 0 and !isWall(world, ant, dirs.secondary)) {
        if (tryMove(world, ant, dirs.secondary)) {
            markTrail(world, ant, dirs.secondary);
            return true;
        }
    }

    // rg_stuck: Переход в режим Wall Follower
    ant.regs[STATE_A] = calcDist(ant);
    ant.regs[STATE_B] = dirs.primary;

    if (ant.id % 2 == 0) {
        ant.regs[STATE_B] = rotateDir(ant.regs[STATE_B], -1); // irh: SUB 1
    } else {
        ant.regs[STATE_B] = rotateDir(ant.regs[STATE_B], 1);  // ilh: ADD 1
    }
    return false; // JMP main (обновление без траты тика)
}

fn wfMode(world: *engine.World, ant: *engine.Ant) bool {
    const current_dist = calcDist(ant);

    // wf_cleared: Обогнули препятствие
    if (current_dist < ant.regs[STATE_A]) {
        ant.regs[STATE_A] = 0;
        return returnGreedy(world, ant);
    }

    // Проактивный отрыв (wf_step_prim / sec)
    if (current_dist == ant.regs[STATE_A]) {
        const dirs = getHomeDirs(ant);
        if (!isWall(world, ant, dirs.primary)) {
            if (tryMove(world, ant, dirs.primary)) {
                ant.regs[STATE_A] = 0;
                markTrail(world, ant, dirs.primary);
                return true;
            }
        }
        if (dirs.secondary != 0 and !isWall(world, ant, dirs.secondary)) {
            if (tryMove(world, ant, dirs.secondary)) {
                ant.regs[STATE_A] = 0;
                markTrail(world, ant, dirs.secondary);
                return true;
            }
        }
    }

    // Точная эмуляция ASM: wf_left_right
    const is_lefty = (ant.id % 2 != 0);

    if (is_lefty) {
        // wf_left: Пробуем state_B - 1
        const attempt1 = rotateDir(ant.regs[STATE_B], -1);
        if (tryMove(world, ant, attempt1)) {
            ant.regs[STATE_B] = attempt1;
            markTrail(world, ant, attempt1);
            return true;
        }
        // Пробуем прямо
        const attempt2 = ant.regs[STATE_B];
        if (tryMove(world, ant, attempt2)) {
            markTrail(world, ant, attempt2);
            return true;
        }
        // Заблокированы -> ADD 1 -> JMP main
        ant.regs[STATE_B] = rotateDir(ant.regs[STATE_B], 1);
        return false;
    } else {
        // wf_right: Пробуем state_B + 1
        const attempt1 = rotateDir(ant.regs[STATE_B], 1);
        if (tryMove(world, ant, attempt1)) {
            ant.regs[STATE_B] = attempt1;
            markTrail(world, ant, attempt1);
            return true;
        }
        // Пробуем прямо
        const attempt2 = ant.regs[STATE_B];
        if (tryMove(world, ant, attempt2)) {
            markTrail(world, ant, attempt2);
            return true;
        }
        // Заблокированы -> SUB 1 -> JMP main
        ant.regs[STATE_B] = rotateDir(ant.regs[STATE_B], -1);
        return false;
    }
}

// ══════════════════════════════════════════════
// ПОДПРОГРАММЫ
// ══════════════════════════════════════════════

fn getBestSign(world: *engine.World, ant: *engine.Ant) i32 {
    var best_val: i32 = 15; // Порог из ASM
    var best_dir: i32 = 0;

    var d: i32 = 1;
    while (d <= 4) : (d += 1) {
        const ch: i32 = switch (d) {
            1 => engine.CH_RED,
            2 => engine.CH_BLUE,
            3 => engine.CH_GREEN,
            4 => engine.CH_YELLOW,
            else => 0,
        };
        const val = world.sniff(ant, ch, 5); // 5 == HERE
        if (val > best_val) {
            best_val = val;
            best_dir = d;
        }
    }
    return best_dir;
}

fn getParticleMove(world: *engine.World, ant: *engine.Ant) i32 {
    const sa = ant.regs[STATE_A];
    const sb = ant.regs[STATE_B];

    if (world.rng.random().intRangeLessThan(i32, 0, 2) == 0) { // gpm_y
        if (sb == 0) return if (sa > 0) 2 else 4;
        return if (sb > 0) 3 else 1;
    } else { // gpm_x
        if (sa == 0) return if (sb > 0) 3 else 1;
        return if (sa > 0) 2 else 4;
    }
}

fn tryMove(world: *engine.World, ant: *engine.Ant, dir: i32) bool {
    if (dir < 1 or dir > 4 or isWall(world, ant, dir)) return false;

    world.move(ant, dir);
    // Точно повторяем tm_n_step, tm_e_step и т.д.
    ant.regs[DX] += engine.DIR_DX[@as(usize, @intCast(dir))];
    ant.regs[DY] += engine.DIR_DY[@as(usize, @intCast(dir))];
    return true;
}

fn markTrail(world: *engine.World, ant: *engine.Ant, move_dir: i32) void {
    const back_ch: i32 = switch (move_dir) {
        1 => engine.CH_GREEN,  // S
        2 => engine.CH_YELLOW, // W
        3 => engine.CH_RED,    // N
        4 => engine.CH_BLUE,   // E
        else => return,
    };
    world.mark(ant, back_ch, 255);
}

fn calcDist(ant: *engine.Ant) i32 {
    const dx = ant.regs[DX];
    const dy = ant.regs[DY];
    const ax = if (dx > 0) dx else -dx;
    const ay = if (dy > 0) dy else -dy;
    return ax + ay;
}

const HomeDirs = struct { primary: i32, secondary: i32 };
fn getHomeDirs(ant: *engine.Ant) HomeDirs {
    const dx = ant.regs[DX];
    const dy = ant.regs[DY];

    const p_x: i32 = if (dx == 0) 0 else if (dx > 0) 4 else 2;
    const p_y: i32 = if (dy == 0) 0 else if (dy > 0) 1 else 3;

    if (p_x == 0) return .{ .primary = p_y, .secondary = 0 };
    if (p_y == 0) return .{ .primary = p_x, .secondary = 0 };

    const ax = if (dx > 0) dx else -dx;
    const ay = if (dy > 0) dy else -dy;

    // В ASM JGT ghd_ret срабатывает ТОЛЬКО если X строго больше Y.
    // Если равны, Y становится Primary (ghd_diff)
    if (ax > ay) {
        return .{ .primary = p_x, .secondary = p_y };
    } else {
        return .{ .primary = p_y, .secondary = p_x };
    }
}

fn isWall(world: *engine.World, ant: *engine.Ant, dir: i32) bool {
    if (dir < 1 or dir > 4) return true;
    const nx = @as(i32, ant.x) + engine.DIR_DX[@as(usize, @intCast(dir))];
    const ny = @as(i32, ant.y) + engine.DIR_DY[@as(usize, @intCast(dir))];
    if (nx < 0 or nx >= engine.GRID_SIZE or ny < 0 or ny >= engine.GRID_SIZE) return true;
    return world.grid[@as(usize, @intCast(ny))][@as(usize, @intCast(nx))].ctype == .WALL;
}

fn rotateDir(dir: i32, step: i32) i32 {
    var d = dir + step;
    if (d > 4) d = 1;
    if (d < 1) d = 4;
    return d;
}