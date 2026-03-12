const std = @import("std");
const engine = @import("engine.zig");
const maps = @import("maps.zig");
const asmlib = @import("asm.zig");
const my_brain = @import("brain.zig");

var world: engine.World = undefined;
var program: []engine.Inst = undefined;
var paused: bool = false;
var delay_ms: u32 = 16;
var current_map_type: maps.MapType = .prairie;

const Mode = enum { native, interpret };
var current_mode: Mode = .interpret;

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    // Load and assemble brain.ant
    const source = try std.fs.cwd().readFileAlloc(allocator, "brain.ant", 1024 * 1024);
    defer allocator.free(source);

    var assembler = asmlib.Assembler.init(allocator);
    defer assembler.deinit();
    program = try assembler.assemble(source);
    defer allocator.free(program);

    // Initial map
    world.initAt(42);
    maps.generate(&world, current_map_type, 0);

    const address = try std.net.Address.parseIp4("127.0.0.1", 8080);
    var server = try address.listen(.{ .reuse_address = true });
    std.debug.print("SWARM UI running at http://127.0.0.1:8080\n", .{});

    // Sim thread
    const sim_thread = try std.Thread.spawn(.{}, simLoop, .{});
    sim_thread.detach();

    while (true) {
        const conn = try server.accept();
        handleRequest(conn, allocator) catch |err| {
            std.debug.print("Request error: {}\n", .{err});
        };
    }
}

fn simLoop() void {
    while (true) {
        if (!paused) {
            // "не СПАТЬ, а тикать как можно чаще, и обновлять через delay"
            // В нативном режиме делаем по 100 шагов за раз, чтобы симуляция была быстрой
            const steps: u32 = if (current_mode == .native) 100 else 1;
            for (0..steps) |_| {
                // if (world.tick >= engine.MAX_TICKS) {
                //     paused = true;
                //     break;
                // }
                switch (current_mode) {
                    .interpret => world.step(program),
                    .native => world.stepNative(my_brain.fastForager),
                }
            }
        }
        std.Thread.sleep(delay_ms * std.time.ns_per_ms);
    }
}

fn handleRequest(conn: std.net.Server.Connection, allocator: std.mem.Allocator) !void {
    defer conn.stream.close();
    var buf: [4096]u8 = undefined;
    const len = try conn.stream.read(&buf);
    const req = buf[0..len];

    if (std.mem.indexOf(u8, req, "GET /state") != null) {
        try sendJsonResponse(conn, allocator);
    } else if (std.mem.indexOf(u8, req, "GET /pause") != null) {
        paused = !paused;
        _ = try conn.stream.write("HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n");
    } else if (std.mem.indexOf(u8, req, "GET /toggle_mode") != null) {
        current_mode = if (current_mode == .native) .interpret else .native;
        _ = try conn.stream.write("HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n");
    } else if (std.mem.indexOf(u8, req, "GET /reset") != null) {
        var prng = std.Random.DefaultPrng.init(@as(u64, @intCast(std.time.timestamp())));
        const types = std.meta.tags(maps.MapType);
        const mtype = types[prng.random().intRangeLessThan(usize, 0, types.len)];
        current_map_type = mtype;
        world.initAt(prng.random().int(u64));
        maps.generate(&world, mtype, @as(u64, @intCast(std.time.timestamp())));
        _ = try conn.stream.write("HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n");
    } else {
        try sendHtml(conn);
    }
}

fn sendJsonResponse(conn: std.net.Server.Connection, allocator: std.mem.Allocator) !void {
    var list = std.ArrayList(u8).empty;
    defer list.deinit(allocator);
    const writer = list.writer(allocator);

    // try writer.writeAll("{\"tick\":");
    // try std.fmt.format(writer, "{d}", .{world.tick});
    // try writer.writeAll(",\"food\":");
    // try std.fmt.format(writer, "{d}", .{world.food_in_nest});
    // try writer.writeAll(",\"map\":\"");
    // try writer.writeAll(@tagName(current_map_type));

    try writer.writeAll("{");
    try std.fmt.format(writer, "\"tick\":{d},", .{world.tick});
    try std.fmt.format(writer, "\"food\":{d},", .{world.food_in_nest});
    try std.fmt.format(writer, "\"mode\":\"{s}\",", .{@tagName(current_mode)});
    try std.fmt.format(writer, "\"map\":\"{s}\",", .{@tagName(current_map_type)});

    try writer.writeAll("\"grid\":[");
    for (0..engine.GRID_SIZE) |y| {
        if (y > 0) try writer.writeAll(",");
        try writer.writeAll("[");
        for (0..engine.GRID_SIZE) |x| {
            if (x > 0) try writer.writeAll(",");
            const cell = &world.grid[y][x];
            try std.fmt.format(writer, "{d}", .{@intFromEnum(cell.ctype)});
        }
        try writer.writeAll("]");
    }
    try writer.writeAll("],\"phero\":[");
    for (0..engine.GRID_SIZE) |y| {
        if (y > 0) try writer.writeAll(",");
        try writer.writeAll("[");
        for (0..engine.GRID_SIZE) |x| {
            if (x > 0) try writer.writeAll(",");
            const p = &world.phero[y][x];
            try std.fmt.format(writer, "[{d:.0},{d:.0},{d:.0},{d:.0}]", .{ p[0], p[1], p[2], p[3] });
        }
        try writer.writeAll("]");
    }
    try writer.writeAll("],\"ants\":[");
    for (&world.ants, 0..) |*ant, i| {
        if (i > 0) try writer.writeAll(",");
        try writer.writeAll("{\"x\":");
        try std.fmt.format(writer, "{d}", .{ant.x});
        try writer.writeAll(",\"y\":");
        try std.fmt.format(writer, "{d}", .{ant.y});
        try writer.writeAll(",\"carrying\":");
        try std.fmt.format(writer, "{}", .{ant.carrying});
        try writer.writeAll(",\"tag\":");
        try std.fmt.format(writer, "{d}", .{ant.tag});
        try writer.writeAll("}");
    }
    try writer.writeAll("]}");

    _ = try conn.stream.write("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nConnection: close\r\n\r\n");
    _ = try conn.stream.write(list.items);
}

fn sendHtml(conn: std.net.Server.Connection) !void {
    const html =
        \\<!DOCTYPE html>
        \\<html>
        \\<head>
        \\  <title>SWARM ANT VISUALIZER</title>
        \\  <style>
        \\    body { background: #1a1a1a; color: #eee; font-family: sans-serif; display: flex; flex-direction: column; align-items: center; }
        \\    canvas { border: 2px solid #333; image-rendering: pixelated; background: #000; }
        \\    .controls { display: flex; gap: 10px; margin: 20px; }
        \\    .mode-native { color: #0f0; font-weight: bold; }
        \\    .mode-interpret { color: #0af; font-weight: bold; }
        \\    button { background: #444; color: white; border: none; padding: 10px 20px; cursor: pointer; border-radius: 4px; }
        \\    button:hover { background: #666; }
        \\  </style>
        \\</head>
        \\<body>
        \\  <h1>SWARM: <span id="mode-display">...</span></h1>
        \\  <div class="stat">Map: <span id="map">...</span> | Tick: <span id="tick">0</span> | Food: <span id="food">0</span></div>
        \\  <canvas id="canvas" width="512" height="512"></canvas>
        \\  <div class="controls">
        \\    <button onclick="fetch('/pause')">Pause/Resume</button>
        \\    <button onclick="fetch('/toggle_mode').then(()=>location.reload())">Switch Mode (Ant/Native)</button>
        \\    <button onclick="fetch('/reset')">Random Map</button>
        \\  </div>
        \\  <script>
        \\    const canvas = document.getElementById('canvas');
        \\    const ctx = canvas.getContext('2d');
        \\    const tickLabel = document.getElementById('tick');
        \\    const foodLabel = document.getElementById('food');
        \\    const mapLabel = document.getElementById('map');
        \\    const colors = ['#1a1a1a', '#888', '#0ff', '#fff']; // EMPTY, WALL, FOOD, NEST
        \\    const modeLabel = document.getElementById('mode-display');
        \\
        \\    async function update() {
        \\      try {
        \\        const res = await fetch('/state');
        \\        const data = await res.json();
        \\        document.getElementById('tick').innerText = data.tick;
        \\        document.getElementById('food').innerText = data.food;
        \\        document.getElementById('map').innerText = data.map;
        \\        modeLabel.innerText = data.mode.toUpperCase();
        \\        modeLabel.className = data.mode === 'native' ? 'mode-native' : 'mode-interpret';
        \\        tickLabel.innerText = data.tick;
        \\        foodLabel.innerText = data.food;
        \\        mapLabel.innerText = data.map;
        \\
        \\        const sz = 512 / 128;
        \\        ctx.clearRect(0, 0, 512, 512);
        \\
        \\        // Draw Grid
        \\        for(let y=0; y<128; y++) {
        \\          for(let x=0; x<128; x++) {
        \\            const cell = data.grid[y][x];
        \\            if(cell > 0) {
        \\              ctx.fillStyle = colors[cell];
        \\              ctx.fillRect(x*sz, y*sz, sz, sz);
        \\            }
        \\            // RGBY Pheromone visualization
        \\            const phero = data.phero ? data.phero[y][x] : [0,0,0,0];
        \\            if(phero[0]>0 || phero[1]>0 || phero[2]>0 || phero[3]>0) {
        \\              const r = Math.min(255, phero[0]);
        \\              const g = Math.min(255, phero[1]);
        \\              const b = Math.min(255, phero[2]);
        \\              const yel = Math.min(255, phero[3]);
        \\              const outR = Math.min(255, r + yel);
        \\              const outG = Math.min(255, g + yel);
        \\              const outB = Math.min(255, b);
        \\              const alpha = Math.max(outR, outG, outB) / 255.0 * 0.8;
        \\              if (alpha > 0) {
        \\                ctx.fillStyle = `rgba(${outR}, ${outG}, ${outB}, ${alpha})`;
        \\                ctx.fillRect(x*sz, y*sz, sz, sz);
        \\              }
        \\            }
        \\          }
        \\        }
        \\
        \\        // Draw Ants
        \\        data.ants.forEach(ant => {
        \\          ctx.fillStyle = ant.carrying ? '#ff0' : '#0f0';
        \\          ctx.fillRect(ant.x*sz, ant.y*sz, sz, sz);
        \\        });
        \\      } catch(e) {}
        \\      requestAnimationFrame(update);
        \\    }
        \\    update();
        \\  </script>
        \\</body>
        \\</html>
    ;
    _ = try conn.stream.write("HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nConnection: close\r\n\r\n");
    _ = try conn.stream.write(html);
}
