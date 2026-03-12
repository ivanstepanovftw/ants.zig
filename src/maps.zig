const std = @import("std");
const engine = @import("engine.zig");

pub const MapType = enum {
    open,
    maze,
    spiral,
    field,
    bridge,
    gauntlet,
    pockets,
    fortress,
    islands,
    chambers,
    prairie,
    brush,
};

pub fn generate(world: *engine.World, mtype: MapType, seed: u64) void {
    var prng = std.Random.DefaultPrng.init(seed);
    const rand = prng.random();

    // Clear world grid and phero via memset optimization
    const flat_grid: *[engine.GRID_SIZE * engine.GRID_SIZE]engine.Cell = @ptrCast(&world.grid);
    @memset(flat_grid, engine.Cell{});

    const flat_phero: *[engine.GRID_SIZE * engine.GRID_SIZE * engine.NUM_PHEROMONE_CHANNELS]f32 = @ptrCast(&world.phero);
    @memset(flat_phero, 0.0);

    // Nest 3x3 at center (default, some maps might override)
    var nest_x: u8 = 63;
    var nest_y: u8 = 63;

    switch (mtype) {
        .open => {
            spawnNest(world, nest_x, nest_y);
            spawnFoodClusters(world, rand, 10, 20);
        },
        .maze => {
            // 1. Сначала заполняем всё поле стенами
            for (0..engine.GRID_SIZE) |y| {
                for (0..engine.GRID_SIZE) |x| {
                    world.grid[y][x].ctype = .WALL;
                }
            }

            // 2. Генерируем лабиринт (блоки 4x4: коридор 2x2, стена 2x2)
            var iy: usize = 0;
            while (iy < 32) : (iy += 1) {
                var ix: usize = 0;
                while (ix < 32) : (ix += 1) {
                    const x = ix * 4;
                    const y = iy * 4;

                    // Делаем ячейку 2x2 пустой
                    var dy: usize = 2;
                    while (dy <= 3) : (dy += 1) {
                        var dx: usize = 2;
                        while (dx <= 3) : (dx += 1) {
                            world.grid[y + dy][x + dx].ctype = .EMPTY;
                        }
                    }

                    // Соединяем ячейки (Binary Tree)
                    var remove_top = rand.boolean();
                    if (ix == 0) remove_top = true;
                    if (iy == 0) remove_top = false;
                    if (ix == 0 and iy == 0) continue;

                    if (remove_top) {
                        world.grid[y][x + 2].ctype = .EMPTY;
                        world.grid[y][x + 3].ctype = .EMPTY;
                        world.grid[y + 1][x + 2].ctype = .EMPTY;
                        world.grid[y + 1][x + 3].ctype = .EMPTY;
                    } else {
                        world.grid[y + 2][x].ctype = .EMPTY;
                        world.grid[y + 3][x].ctype = .EMPTY;
                        world.grid[y + 2][x + 1].ctype = .EMPTY;
                        world.grid[y + 3][x + 1].ctype = .EMPTY;
                    }
                }
            }

            // 3. Добавляем рамку 2 пикселя по краям (чтобы не было обрезанных коридоров)
            for (0..engine.GRID_SIZE) |i| {
                // Правая и нижняя стороны
                world.grid[i][engine.GRID_SIZE - 1].ctype = .WALL;
                world.grid[i][engine.GRID_SIZE - 2].ctype = .WALL;
                world.grid[engine.GRID_SIZE - 1][i].ctype = .WALL;
                world.grid[engine.GRID_SIZE - 2][i].ctype = .WALL;
                // Верхняя и левая для симметрии
                world.grid[i][0].ctype = .WALL;
                world.grid[i][1].ctype = .WALL;
                world.grid[0][i].ctype = .WALL;
                world.grid[1][i].ctype = .WALL;
            }

            // 4. Очищаем зону вокруг гнезда, чтобы был просторный хаб
            spawnNest(world, nest_x, nest_y);
            const r: i32 = 6;
            var cy: i32 = -r;
            while (cy <= r) : (cy += 1) {
                var cx: i32 = -r;
                while (cx <= r) : (cx += 1) {
                    const py = @as(i32, @intCast(nest_y)) + cy;
                    const px = @as(i32, @intCast(nest_x)) + cx;
                    if (px >= 0 and px < engine.GRID_SIZE and py >= 0 and py < engine.GRID_SIZE) {
                        const uy = @as(usize, @intCast(py));
                        const ux = @as(usize, @intCast(px));
                        if (world.grid[uy][ux].ctype == .WALL) world.grid[uy][ux].ctype = .EMPTY;
                    }
                }
            }
            spawnNest(world, nest_x, nest_y);

            // 5. Еды в ~1.5 раза больше (увеличили и количество кучек, и их размер)
            spawnFoodClusters(world, rand, 22, 12);
        },
        .spiral => {
            spawnNest(world, nest_x, nest_y);
            const cx: f32 = 64.0;
            const cy: f32 = 64.0;
            for (1..6) |ring| {
                const radius = @as(f32, @floatFromInt(ring * 10 + 5));
                const gap_angle = rand.float(f32) * std.math.pi * 2.0;
                for (0..engine.GRID_SIZE) |y| {
                    for (0..engine.GRID_SIZE) |x| {
                        const dx = @as(f32, @floatFromInt(x)) - cx;
                        const dy = @as(f32, @floatFromInt(y)) - cy;
                        const dist = std.math.sqrt(dx * dx + dy * dy);
                        const angle = std.math.atan2(dy, dx);
                        if (@abs(dist - radius) < 1.5) {
                            var diff = angle - gap_angle;
                            while (diff < -std.math.pi) diff += std.math.pi * 2.0;
                            while (diff > std.math.pi) diff -= std.math.pi * 2.0;
                            if (@abs(diff) > 0.4) {
                                world.grid[y][x].ctype = .WALL;
                            }
                        }
                    }
                }
            }
            spawnFoodClusters(world, rand, 10, 15);
        },
        .field => {
            spawnNest(world, nest_x, nest_y);

            // Всего 8 нитей для эффекта "Nearly open"
            for (0..8) |_| {
                var cur_x = rand.float(f32) * @as(f32, @floatFromInt(engine.GRID_SIZE));
                var cur_y = rand.float(f32) * @as(f32, @floatFromInt(engine.GRID_SIZE));

                var angle = rand.float(f32) * std.math.pi * 2.0;
                var angle_vel: f32 = (rand.float(f32) - 0.5) * 0.05;

                // Используем usize, чтобы компилятор не ругался в цикле for
                const total_steps = rand.intRangeAtMost(usize, 150, 300);

                const solid_part = rand.intRangeAtMost(usize, 10, 16); // Целая часть
                const gap_part = rand.intRangeAtMost(usize, 2, 6); // Пропуск
                const period = solid_part + gap_part;

                for (0..total_steps) |step| {
                    // Плавное движение
                    cur_x += std.math.cos(angle);
                    cur_y += std.math.sin(angle);

                    angle += angle_vel;
                    angle_vel += (rand.float(f32) - 0.5) * 0.01;
                    angle_vel = std.math.clamp(angle_vel, -0.06, 0.06);

                    // Рисуем длинный отрезок, пропускаем короткий
                    if (step % period < solid_part) {
                        const ix = @as(i32, @intFromFloat(cur_x));
                        const iy = @as(i32, @intFromFloat(cur_y));

                        if (ix >= 0 and ix < engine.GRID_SIZE and iy >= 0 and iy < engine.GRID_SIZE) {
                            const ux = @as(usize, @intCast(ix));
                            const uy = @as(usize, @intCast(iy));

                            if (!isNear(ux, uy, nest_x, nest_y, 10)) {
                                world.grid[uy][ux].ctype = .WALL;
                            }
                        }
                    }
                }
            }
            spawnFoodClusters(world, rand, 10, 15);
        },
        .bridge => {
            // Гнездо сверху по центру (как на скриншоте)
            const nx: u8 = 64;
            const ny: u8 = 20;
            spawnNest(world, nx - 1, ny - 1);
            nest_x = nx;
            nest_y = ny;

            const freq: f32 = 0.12;
            const amp: f32 = 3.5;
            const phase = rand.float(f32) * 6.28;

            // Рисуем извилистую стену
            for (0..engine.GRID_SIZE) |x| {
                const dy = std.math.sin(@as(f32, @floatFromInt(x)) * freq + phase) * amp;
                const base_y = 64 + @as(i32, @intFromFloat(dy));

                // Рандомная толщина 2-4 пикселя
                const thickness = rand.intRangeAtMost(i32, 2, 4);

                // Исправленное деление: используем @divTrunc
                const start_ty = -@divTrunc(thickness, 2);
                var t_offset: i32 = 0;
                while (t_offset < thickness) : (t_offset += 1) {
                    const final_y = base_y + start_ty + t_offset;
                    if (final_y >= 0 and final_y < engine.GRID_SIZE) {
                        world.grid[@as(usize, @intCast(final_y))][x].ctype = .WALL;
                    }
                }
            }

            // Рандомные проёмы шириной 2-5 пикселей
            const gap_count = rand.intRangeAtMost(u8, 3, 5);
            for (0..gap_count) |_| {
                const start_x = rand.intRangeAtMost(usize, 10, 110);
                const gap_w = rand.intRangeAtMost(usize, 2, 5);

                var gx: usize = 0;
                while (gx < gap_w) : (gx += 1) {
                    const cur_x = start_x + gx;
                    if (cur_x < engine.GRID_SIZE) {
                        // Прорубаем проход (вертикальный зазор)
                        for (50..80) |y| {
                            world.grid[y][cur_x].ctype = .EMPTY;
                        }
                    }
                }
            }

            // Еда внизу
            for (0..20) |_| {
                const fx = rand.intRangeAtMost(u8, 10, 118);
                const fy = rand.intRangeAtMost(u8, 85, 120);
                placeFood(world, fx, fy, 10);
            }
        },
        .gauntlet => {
            // 1. Гнездо в крайнем правом (5-м) отсеке
            const nx: u8 = 115;
            const ny: u8 = 63;
            spawnNest(world, nx, ny);
            nest_x = nx;
            nest_y = ny;

            // 2. Рамка по периметру
            for (0..engine.GRID_SIZE) |i| {
                world.grid[i][0].ctype = .WALL;
                world.grid[i][127].ctype = .WALL;
                world.grid[0][i].ctype = .WALL;
                world.grid[127][i].ctype = .WALL;
            }

            // 3. 4 вертикальные стены, разделяющие карту на 5 отсеков
            const wall_xs = [_]usize{ 25, 50, 75, 100 };
            for (wall_xs) |wx| {
                const gap_h = rand.intRangeAtMost(u8, 2, 4);
                const gap_y = rand.intRangeAtMost(u8, 10, 110);

                for (1..127) |y| {
                    if (y < gap_y or y >= gap_y + gap_h) {
                        world.grid[y][wx].ctype = .WALL;
                    }
                }
            }

            // 4. Распределяем еду только в первые 4 отсека
            // i=0 (0-24), i=1 (26-49), i=2 (51-74), i=3 (76-99)
            var i: usize = 0;
            while (i < 4) : (i += 1) {
                const start_x = i * 25 + 5;
                const end_x = i * 25 + 20;

                // По 5 кластеров в каждый из первых четырех отсеков
                for (0..5) |_| {
                    const fx = rand.intRangeAtMost(u8, @as(u8, @intCast(start_x)), @as(u8, @intCast(end_x)));
                    const fy = rand.intRangeAtMost(u8, 5, 122);
                    placeFood(world, fx, fy, 10);
                }
            }
            // Отсек после x=100 остается пустым, там только гнездо
        },
        .pockets => {
            spawnNest(world, nest_x, nest_y);
            for (0..15) |_| {
                const cx = rand.intRangeLessThan(u8, 10, 118);
                const cy = rand.intRangeLessThan(u8, 10, 118);
                if (isNear(cx, cy, nest_x, nest_y, 15)) continue;
                // Draw circle wall
                const radius: f32 = 6.0;
                const gap_angle = rand.float(f32) * std.math.pi * 2.0;
                for (0..engine.GRID_SIZE) |y| {
                    for (0..engine.GRID_SIZE) |x| {
                        const dx = @as(f32, @floatFromInt(x)) - @as(f32, @floatFromInt(cx));
                        const dy = @as(f32, @floatFromInt(y)) - @as(f32, @floatFromInt(cy));
                        const dist = std.math.sqrt(dx * dx + dy * dy);
                        const angle = std.math.atan2(dy, dx);
                        if (@abs(dist - radius) < 1.0) {
                            var diff = angle - gap_angle;
                            while (diff < -std.math.pi) diff += std.math.pi * 2.0;
                            while (diff > std.math.pi) diff -= std.math.pi * 2.0;
                            if (@abs(diff) > 0.3) {
                                world.grid[y][x].ctype = .WALL;
                            }
                        }
                    }
                }
                // Food inside
                placeFood(world, cx, cy, 20);
            }
        },
        .fortress => {
            // Гнездо в верхнем левом углу
            const nx: u8 = 10;
            const ny: u8 = 10;
            spawnNest(world, nx, ny);
            nest_x = nx + 1;
            nest_y = ny + 1;

            const cx: f32 = 64.0;
            const cy: f32 = 64.0;

            // Генерируем 4 волнистых кольца вокруг центра
            for (1..5) |ring| {
                const base_radius = @as(f32, @floatFromInt(ring * 12 + 8));
                // Рандомный угол прохода для каждого кольца
                const gap_angle = rand.float(f32) * std.math.pi * 2.0;
                // Параметры "волнистости"
                const amp = rand.float(f32) * 1.5 + 1.0;
                const freq = rand.float(f32) * 2.0 + 3.0;

                for (0..engine.GRID_SIZE) |y| {
                    for (0..engine.GRID_SIZE) |x| {
                        const dx = @as(f32, @floatFromInt(x)) - cx;
                        const dy = @as(f32, @floatFromInt(y)) - cy;
                        const dist = std.math.sqrt(dx * dx + dy * dy);
                        const angle = std.math.atan2(dy, dx);

                        // Формула волнистого радиуса
                        const wavy_radius = base_radius + std.math.sin(angle * freq) * amp;

                        // Рисуем стену толщиной в 1 пиксель
                        if (@abs(dist - wavy_radius) < 0.7) {
                            // Проверяем, не попадает ли точка в проход (gate)
                            var angle_diff = angle - gap_angle;
                            while (angle_diff < -std.math.pi) angle_diff += std.math.pi * 2.0;
                            while (angle_diff > std.math.pi) angle_diff -= std.math.pi * 2.0;

                            // Если угол не в пределах прохода, ставим стену
                            if (@abs(angle_diff) > 0.3) {
                                world.grid[y][x].ctype = .WALL;
                            }
                        }
                    }
                }
            }

            // Большая центральная куча еды
            for (0..engine.GRID_SIZE) |y| {
                for (0..engine.GRID_SIZE) |x| {
                    const dx = @as(f32, @floatFromInt(x)) - cx;
                    const dy = @as(f32, @floatFromInt(y)) - cy;
                    const dist = std.math.sqrt(dx * dx + dy * dy);
                    // Плотное ядро еды радиусом 8 пикселей
                    if (dist < 8.0) {
                        if (world.grid[y][x].ctype == .EMPTY) {
                            world.grid[y][x].ctype = .FOOD;
                            const amt: u8 = 10;
                            world.grid[y][x].food = amt;
                            world.food_total += amt;
                        }
                    }
                }
            }

            // Немного разбросанной еды между кольцами
            spawnFoodClusters(world, rand, 10, 5);
        },
        .islands => {
            const count = rand.intRangeAtMost(usize, 3, 5);
            const spacing = 128 / count;

            // 1. Рисуем сплошные стены и рамку
            for (0..engine.GRID_SIZE) |y| {
                for (0..engine.GRID_SIZE) |x| {
                    const is_h_wall = (y % spacing < 2);
                    const is_v_wall = (x % spacing < 2);
                    const is_edge = (x >= engine.GRID_SIZE - 2 or y >= engine.GRID_SIZE - 2);
                    if (is_h_wall or is_v_wall or is_edge) {
                        world.grid[y][x].ctype = .WALL;
                    }
                }
            }

            // 2. Двери в рандомных местах каждого сегмента
            for (0..count) |ix| {
                for (0..count) |iy| {
                    // Проход в стене справа от комнаты
                    if (ix < count - 1) {
                        const wx = (ix + 1) * spacing;
                        // Выбираем случайный Y внутри сегмента стены (отступаем от углов)
                        const dy = 3 + rand.intRangeLessThan(usize, 0, spacing - 7);
                        const wy = iy * spacing + dy;
                        var k: usize = 0;
                        while (k < 3) : (k += 1) { // Ширина двери 3 пикселя
                            if (wy + k < engine.GRID_SIZE) {
                                world.grid[wy + k][wx].ctype = .EMPTY;
                                world.grid[wy + k][wx + 1].ctype = .EMPTY;
                            }
                        }
                    }
                    // Проход в стене снизу от комнаты
                    if (iy < count - 1) {
                        const wy = (iy + 1) * spacing;
                        const dx = 3 + rand.intRangeLessThan(usize, 0, spacing - 7);
                        const wx = ix * spacing + dx;
                        var k: usize = 0;
                        while (k < 3) : (k += 1) {
                            if (wx + k < engine.GRID_SIZE) {
                                world.grid[wy][wx + k].ctype = .EMPTY;
                                world.grid[wy + 1][wx + k].ctype = .EMPTY;
                            }
                        }
                    }
                }
            }

            // 3. Гнездо в центре случайной комнаты
            const n_ix = rand.intRangeLessThan(usize, 0, count);
            const n_iy = rand.intRangeLessThan(usize, 0, count);
            nest_x = @as(u8, @intCast(n_ix * spacing + spacing / 2 - 1));
            nest_y = @as(u8, @intCast(n_iy * spacing + spacing / 2 - 1));
            spawnNest(world, nest_x, nest_y);

            // 4. Разнообразная еда в комнатах
            for (0..count) |ix| {
                for (0..count) |iy| {
                    if (ix == n_ix and iy == n_iy) continue; // Пропускаем комнату с гнездом

                    const flavor = rand.intRangeLessThan(u8, 0, 3);
                    const cx = ix * spacing;
                    const cy = iy * spacing;

                    switch (flavor) {
                        0 => { // Тип 1: Кластер в центре
                            placeFood(world, @as(u8, @intCast(cx + spacing / 2)), @as(u8, @intCast(cy + spacing / 2)), 14);
                        },
                        1 => { // Тип 2: Рассыпано вдоль стен
                            for (0..20) |_| {
                                const side = rand.intRangeLessThan(u8, 0, 4);
                                const offset = 2 + rand.intRangeLessThan(usize, 0, spacing - 4);
                                var fx: usize = 0;
                                var fy: usize = 0;
                                switch (side) {
                                    0 => {
                                        fx = cx + 3;
                                        fy = cy + offset;
                                    }, // Слева
                                    1 => {
                                        fx = cx + spacing - 3;
                                        fy = cy + offset;
                                    }, // Справа
                                    2 => {
                                        fx = cx + offset;
                                        fy = cy + 3;
                                    }, // Сверху
                                    3 => {
                                        fx = cx + offset;
                                        fy = cy + spacing - 3;
                                    }, // Снизу
                                    else => unreachable,
                                }
                                if (fx < 128 and fy < 128 and world.grid[fy][fx].ctype == .EMPTY) {
                                    world.grid[fy][fx].ctype = .FOOD;
                                    world.grid[fy][fx].food = 10;
                                    world.food_total += 10;
                                }
                            }
                        },
                        else => {}, // Тип 3: Пустая комната
                    }
                }
            }
        },
        .chambers => {
            // 1. Заполняем всё поле стенами
            for (0..engine.GRID_SIZE) |y| {
                for (0..engine.GRID_SIZE) |x| {
                    world.grid[y][x].ctype = .WALL;
                }
            }

            // Гнездо в центре
            nest_x = 63;
            nest_y = 63;
            spawnNest(world, nest_x, nest_y);

            // 2. Генерируем 10-12 камер
            for (0..12) |_| {
                const cw = rand.intRangeAtMost(usize, 8, 14);
                const ch = rand.intRangeAtMost(usize, 8, 14);
                const cx = rand.intRangeAtMost(usize, 10, 110);
                const cy = rand.intRangeAtMost(usize, 10, 110);

                // Выкапываем прямоугольную комнату
                for (0..ch) |dy| {
                    for (0..cw) |dx| {
                        const x = cx + dx;
                        const y = cy + dy;
                        if (x < engine.GRID_SIZE and y < engine.GRID_SIZE) {
                            world.grid[y][x].ctype = .EMPTY;
                        }
                    }
                }

                // Кладем еду в камеру
                placeFood(world, @as(u8, @intCast(cx + cw / 2)), @as(u8, @intCast(cy + ch / 2)), 16);

                // 3. Прокладываем Г-образный коридор шириной 2 пикселя до центра
                var cur_x = cx + cw / 2;
                var cur_y = cy + ch / 2;
                const tx: usize = 64;
                const ty: usize = 64;

                // Случайно выбираем: сначала идти по X или по Y (для разнообразия сети как на фото)
                if (rand.boolean()) {
                    // Сначала по горизонтали
                    while (cur_x != tx) {
                        if (cur_y < 127) {
                            world.grid[cur_y][cur_x].ctype = .EMPTY;
                            world.grid[cur_y + 1][cur_x].ctype = .EMPTY;
                        }
                        if (cur_x < tx) cur_x += 1 else cur_x -= 1;
                    }
                    // Затем по вертикали
                    while (cur_y != ty) {
                        if (cur_x < 127) {
                            world.grid[cur_y][cur_x].ctype = .EMPTY;
                            world.grid[cur_y][cur_x + 1].ctype = .EMPTY;
                        }
                        if (cur_y < ty) cur_y += 1 else cur_y -= 1;
                    }
                } else {
                    // Сначала по вертикали
                    while (cur_y != ty) {
                        if (cur_x < 127) {
                            world.grid[cur_y][cur_x].ctype = .EMPTY;
                            world.grid[cur_y][cur_x + 1].ctype = .EMPTY;
                        }
                        if (cur_y < ty) cur_y += 1 else cur_y -= 1;
                    }
                    // Затем по горизонтали
                    while (cur_x != tx) {
                        if (cur_y < 127) {
                            world.grid[cur_y][cur_x].ctype = .EMPTY;
                            world.grid[cur_y + 1][cur_x].ctype = .EMPTY;
                        }
                        if (cur_x < tx) cur_x += 1 else cur_x -= 1;
                    }
                }
            }

            // Финально очищаем зону гнезда
            spawnNest(world, nest_x, nest_y);
        },
        .prairie => {
            spawnNest(world, nest_x, nest_y);
            for (0..20000) |_| {
                const x = rand.intRangeLessThan(u8, 0, engine.GRID_SIZE);
                const y = rand.intRangeLessThan(u8, 0, engine.GRID_SIZE);
                if (world.grid[y][x].ctype == .EMPTY) {
                    world.grid[y][x].ctype = .FOOD;
                    world.grid[y][x].food += 1;
                }
            }
        },
        .brush => {
            spawnNest(world, nest_x, nest_y);
            for (0..1500) |_| {
                const x = rand.intRangeLessThan(u8, 0, engine.GRID_SIZE);
                const y = rand.intRangeLessThan(u8, 0, engine.GRID_SIZE);
                if (!isNear(x, y, nest_x, nest_y, 4)) {
                    world.grid[y][x].ctype = .WALL;
                }
            }
            spawnFoodClusters(world, rand, 20, 10);
        },
    }

    // The nest_x and nest_y variables are updated within the map generation logic
    // to reflect the actual nest location for each map type.
    // The final spawnAnts call uses these updated coordinates.
    world.spawnAnts(nest_x, nest_y);
}

fn spawnNest(world: *engine.World, nx: u8, ny: u8) void {
    for (ny..ny + 3) |y| {
        for (nx..nx + 3) |x| {
            if (y < engine.GRID_SIZE and x < engine.GRID_SIZE) {
                world.grid[y][x].ctype = .NEST;
            }
        }
    }
}

fn spawnFoodClusters(world: *engine.World, rand: std.Random, count: usize, size: usize) void {
    for (0..count) |_| {
        const fx = rand.intRangeAtMost(u8, 10, 118);
        const fy = rand.intRangeAtMost(u8, 10, 118);
        placeFood(world, fx, fy, size);
    }
}

fn placeFood(world: *engine.World, fx: u8, fy: u8, size: usize) void {
    var i: usize = 0;
    while (i < size) : (i += 1) {
        const dx = @as(i32, @intCast(i % 5)) - 2;
        const dy = @as(i32, @intCast(i / 5)) - 2;
        const nx = @as(i32, fx) + dx;
        const ny = @as(i32, fy) + dy;
        if (nx >= 0 and nx < engine.GRID_SIZE and ny >= 0 and ny < engine.GRID_SIZE) {
            const ux = @as(usize, @intCast(nx));
            const uy = @as(usize, @intCast(ny));
            if (world.grid[uy][ux].ctype == .EMPTY) {
                world.grid[uy][ux].ctype = .FOOD;
                const amt: u8 = 10;
                world.grid[uy][ux].food = amt;
                world.food_total += amt;
            }
        }
    }
}

fn isNear(x: usize, y: usize, nx: usize, ny: usize, dist: usize) bool {
    const dx = if (x > nx) x - nx else nx - x;
    const dy = if (y > ny) y - ny else ny - y;
    return dx < dist and dy < dist;
}
