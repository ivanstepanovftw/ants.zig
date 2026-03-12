const std = @import("std");
const Allocator = std.mem.Allocator;
const cl = @import("opencl");

// Downstream demos should import this
pub const std_options = std.Options{
    .log_level = .debug,
    .logFn = log,
};

var log_verbose: bool = true;

pub fn log(
    comptime level: std.log.Level,
    comptime scope: @TypeOf(.EnumLiteral),
    comptime format: []const u8,
    args: anytype,
) void {
    _ = scope;
    const prefix = comptime level.asText();
    std.debug.print(prefix ++ ": " ++ format ++ "\n", args);
}

pub fn fail(comptime fmt: []const u8, args: anytype) noreturn {
    std.log.err(fmt, args);
    std.process.exit(1);
}

const DeviceAndPlatform = struct { cl.Platform, cl.Device };

pub fn parseOptions(a: Allocator) !DeviceAndPlatform {
    var args = try std.process.argsWithAllocator(a);
    defer args.deinit();

    const exe_name = args.next().?;

    var platform: ?[]const u8 = null;
    var device: ?[]const u8 = null;
    var help: bool = false;

    while (args.next()) |arg| {
        if (std.mem.eql(u8, arg, "--platform") or std.mem.eql(u8, arg, "-p")) {
            platform = args.next() orelse fail("missing argument to option {s}", .{arg});
        } else if (std.mem.eql(u8, arg, "--device") or std.mem.eql(u8, arg, "-d")) {
            device = args.next() orelse fail("missing argument to option {s}", .{arg});
        } else if (std.mem.eql(u8, arg, "--help") or std.mem.eql(u8, arg, "-h")) {
            help = true;
        } else if (std.mem.eql(u8, arg, "--verbose") or std.mem.eql(u8, arg, "-v")) {
            log_verbose = true;
        } else {
            fail("unknown option '{s}'", .{arg});
        }
    }

    if (help) {
        std.debug.print(
            \\usage: {s} [options...]
            \\
            \\Options:
            \\--platform|-p <platform>  OpenCL platform name to use. By default, uses the
            \\                          first platform that has any devices available.
            \\--device|-d <device>      OpenCL device name to use. If --platform is left
            \\                          unspecified, all devices of all platforms are
            \\                          matched. By default, uses the first device of the
            \\                          platform.
            \\--verbose|-v              Turn on verbose logging.
            \\--help -h                 Show this message and exit.
            \\
        ,
            .{exe_name},
        );
        std.process.exit(0);
    }
    // std.log.debug("Effective log level: {any}", .{std.log.gpa.?.default_level});
    return try pickPlatformAndDevice(a, platform, device);
}

fn deviceSupportsSpirv(a: Allocator, device: cl.Device) !bool {
    // TODO: Check for OpenCL 3.0 before accessing this function?
    const ils = try device.getILsWithVersion(a);
    defer a.free(ils);

    for (ils) |il| {
        // TODO: Minimum version?
        if (std.mem.eql(u8, il.getName(), "SPIR-V")) {
            std.log.debug("Support for SPIR-V version {}.{}.{} detected for device", .{
                il.version.major,
                il.version.minor,
                il.version.patch,
            });
            return true;
        }
    }
    std.log.debug("No SPIR-V support detected for device.", .{});
    return false;
}

fn pickPlatformAndDevice(
    a: Allocator,
    maybe_platform_query: ?[]const u8,
    maybe_device_query: ?[]const u8,
) !DeviceAndPlatform {
    const platforms = try cl.getPlatforms(a);
    defer a.free(platforms);
    std.log.debug("{} OpenCL platform(s) available.", .{platforms.len});

    if (platforms.len == 0) {
        fail("No OpenCL platforms available.", .{});
    }

    std.log.info("Available platforms:", .{});
    for (platforms) |p_handle| {
        const name_str = p_handle.getName(a) catch |err| {
            std.log.warn("Failed to get name for a platform: {any}", .{err});
            continue;
        };
        defer a.free(name_str); // Name string is allocated by getName
        std.log.info("- {s}", .{name_str});
    }

    for (platforms) |platform_handle| {
        const platform_name_str = platform_handle.getName(a) catch |err| {
            std.log.warn("Skipping platform due to getName error: {any}", .{err});
            continue;
        };
        defer a.free(platform_name_str);

        if (maybe_platform_query) |platform_query| {
            if (std.mem.indexOf(u8, platform_name_str, platform_query) == null) {
                continue;
            }
        }
        std.log.debug("Trying platform '{s}'", .{platform_name_str});

        const devices = try platform_handle.getDevices(a, cl.DeviceType.all); // Allocates []cl.Device
        defer a.free(devices);

        if (devices.len == 0) {
            if (maybe_platform_query != null) { // Only fail if a specific platform was requested
                fail("Platform '{s}' has no devices available.", .{platform_name_str});
            }
            std.log.debug("Platform '{s}' has no devices, skipping.", .{platform_name_str});
            continue;
        }

        for (devices) |device_handle| {
            const device_name_str = device_handle.getName(a) catch |err| {
                std.log.warn("Skipping device on platform '{s}' due to getName error: {any}", .{ platform_name_str, err });
                continue;
            };
            defer a.free(device_name_str);

            if (maybe_device_query) |device_query| {
                if (std.mem.indexOf(u8, device_name_str, device_query) == null) {
                    continue;
                }
            }
            std.log.debug("Trying device '{s}' on platform '{s}'", .{ device_name_str, platform_name_str });

            if (!try deviceSupportsSpirv(a, device_handle)) {
                std.log.warn("Device '{s}' on platform '{s}' does not support SPIR-V ingestion. Skipping.", .{ device_name_str, platform_name_str });
                if (maybe_device_query != null) { // Only fail if a specific device was requested
                    fail("Requested device '{s}' on platform '{s}' does not support SPIR-V.", .{ device_name_str, platform_name_str });
                }
                continue;
            }

            std.log.info("Selected platform: '{s}'", .{platform_name_str});
            std.log.info("Selected device: '{s}'", .{device_name_str});
            return .{ .@"0" = platform_handle, .@"1" = device_handle };
        }

        if (maybe_device_query) |device_query_val| {
            // If a platform was specified, and we are here, it means no device matched on that platform
            if (maybe_platform_query != null) {
                fail("Platform '{s}' does not have any device that matches '{s}' and supports SPIR-V.", .{ platform_name_str, device_query_val });
            }
            // If no platform was specified, we continue to the next platform
        }
    }

    if (maybe_platform_query) |platform_query_val| {
        fail("No OpenCL platform found matching '{s}' with suitable SPIR-V devices.", .{platform_query_val});
    } else if (maybe_device_query) |device_query_val| {
        fail("No OpenCL device found matching '{s}' that supports SPIR-V across all platforms.", .{device_query_val});
    }

    fail("Could not find any suitable OpenCL platform and device supporting SPIR-V.", .{});
}

pub fn buildSpvProgram(a: Allocator, context: cl.Context, device: cl.Device, spv: []const u8) !cl.Program {
    std.log.debug("Creating OpenCL program from SPIR-V IL (size: {} bytes)...", .{spv.len});

    const program = try cl.createProgramWithIL(context, spv);
    errdefer program.release();

    std.log.debug("Building OpenCL program for device...", .{});
    program.build(&.{device}, "") catch |err| {
        if (err == error.BuildProgramFailure) {
            const build_log = try program.getBuildLog(a, device);
            defer a.free(build_log);
            std.log.err("clBuildProgram():\n{s}", .{build_log});
        }
        return err;
    };

    std.log.debug("OpenCL program built successfully from SPIR-V.", .{});
    return program;
}

pub noinline fn binarizeImage(
    pixels: []const u8,
    thresholds: []const u8,
    features: []u8,
    method_unused: enum {
        branch,
        vectorized,
        vectorized2,
    }, // .vectorized
) void {
    _ = method_unused;
    const method: enum {
        branch,
        vectorized,
        vectorized2,
    } = .vectorized2;
    // const n_bits = pixels.len * thresholds.len;
    // const n_bytes = root.divCeil(n_bits, 8);
    // @memset(features[0..n_bytes], 0);
    @memset(features, 0);

    switch (method) {
        .branch => {
            for (pixels, 0..) |pixel, i_pixel| {
                for (thresholds, 0..) |threshold, i_thresh| {
                    if (pixel > threshold) {
                        const bit_idx = (i_pixel * thresholds.len) + i_thresh;
                        setBitInArray(features.ptr, bit_idx, true);
                    }
                }
            }
        },
        .vectorized => {
            const simd_width = std.simd.suggestVectorLength(u8) orelse 1; // AVX2: 32

            for (pixels, 0..) |pixel, i_pixel| {
                const bit_offset = i_pixel * thresholds.len;
                const pixel_vec: @Vector(simd_width, u8) = @splat(pixel);
                var i_thresh: usize = 0;
                while (i_thresh + simd_width <= thresholds.len) : (i_thresh += simd_width) {
                    const threshold_vec: @Vector(simd_width, u8) = @bitCast(thresholds[i_thresh..][0..simd_width].*);
                    const cmp_vec: @Vector(simd_width, bool) = pixel_vec > threshold_vec;
                    const feature_vec: @Vector(simd_width / 8, u8) = @bitCast(cmp_vec);
                    const byte_idx = (bit_offset + i_thresh) / 8;
                    const output_ptr: *@Vector(simd_width / 8, u8) = @ptrCast(@alignCast(&features[byte_idx]));
                    output_ptr.* = feature_vec;
                }
                while (i_thresh < thresholds.len) : (i_thresh += 1) {
                    if (pixel > thresholds[i_thresh]) {
                        const bit_idx = bit_offset + i_thresh;
                        setBitInArray(features, bit_idx, true);
                    }
                }
            }
        },
        .vectorized2 => {
            @memset(features, 0);

            var out_byte_idx: usize = 0;

            // Сначала идем по порогам (Channel-first/Planar format)
            for (thresholds) |thresh| {
                // Размножаем 1 порог на весь AVX2 вектор
                const v_thresh: @Vector(32, u8) = @splat(thresh);
                var i: usize = 0;

                // 1. Ультрабыстрая AVX2 ветка: 32 пикселя за 1 такт
                while (i + 32 <= pixels.len) : (i += 32) {
                    const v_pixels: @Vector(32, u8) = pixels[i..][0..32].*;
                    const cmp: @Vector(32, bool) = v_pixels > v_thresh;

                    // Магия Zig: @bitCast превращает 32 булевых значения в 1 целое 32-битное число
                    const mask: u32 = @bitCast(cmp);

                    // Записываем сразу 4 байта (32 бита)
                    const out_ptr: *align(1) u32 = @ptrCast(&features[out_byte_idx]);
                    out_ptr.* = mask;

                    out_byte_idx += 4;
                }

                // 2. Хвост: 16 пикселей (SSE2) - для MNIST (784 % 32 = 16) он выполнится ровно 1 раз
                while (i + 16 <= pixels.len) : (i += 16) {
                    const v_pixels: @Vector(16, u8) = pixels[i..][0..16].*;
                    const cmp: @Vector(16, bool) = v_pixels > @as(@Vector(16, u8), @splat(thresh));
                    const mask: u16 = @bitCast(cmp);

                    const out_ptr: *align(1) u16 = @ptrCast(&features[out_byte_idx]);
                    out_ptr.* = mask;

                    out_byte_idx += 2;
                }

                // 3. Хвост: 8 пикселей
                while (i + 8 <= pixels.len) : (i += 8) {
                    const v_pixels: @Vector(8, u8) = pixels[i..][0..8].*;
                    const cmp: @Vector(8, bool) = v_pixels > @as(@Vector(8, u8), @splat(thresh));
                    const mask: u8 = @bitCast(cmp);

                    features[out_byte_idx] = mask;
                    out_byte_idx += 1;
                }

                // 4. Скалярный фолбэк для остатка от 1 до 7 пикселей (если размер не кратен 8)
                if (i < pixels.len) {
                    var mask: u8 = 0;
                    var bit: u3 = 0;
                    while (i < pixels.len) : (i += 1) {
                        if (pixels[i] > thresh) {
                            mask |= @as(u8, 1) << bit;
                        }
                        bit += 1;
                    }
                    features[out_byte_idx] = mask;
                    out_byte_idx += 1;
                }
            }
        },
    }
}

pub inline fn divCeil(a: anytype, b: anytype) @TypeOf(a + b) {
    return (a + b - 1) / b;
}

pub inline fn alignForward(value: anytype, mod: anytype) @TypeOf(value + mod) {
    return (value + mod - 1) / mod * mod;
}

/// Возвращает true, если бит по индексу bit_index установлен.
/// Работает для u8, u32, u64, usize.
pub inline fn getBit(integer: anytype, bit_index: anytype) bool {
    const T = @TypeOf(integer);
    // Для u8 сдвиг должен быть u3, для u64 — u6. Вычисляем это автоматически.
    const ShiftType = std.math.Log2Int(T);
    return (integer & (@as(T, 1) << @as(ShiftType, @intCast(bit_index)))) != 0;
}

/// Устанавливает бит в значение value и возвращает новое число.
/// Branchless реализация.
pub inline fn setBit(integer: anytype, bit_index: anytype, value: bool) @TypeOf(integer) {
    const T = @TypeOf(integer);
    const ShiftType = std.math.Log2Int(T);

    const shift = @as(ShiftType, @intCast(bit_index));
    const mask = @as(T, 1) << shift;
    // Преобразуем bool (0/1) к типу числа и сдвигаем
    const v_bit = @as(T, @intFromBool(value)) << shift;

    return (integer & ~mask) | v_bit;
}

/// Читает бит из массива, слайса или указателя на массив.
/// Автоматически определяет размер элемента (u8, usize и т.д.).
pub inline fn getBitInArray(bytes: anytype, global_bit_index: usize) bool {
    // bytes[0] работает для []u8, *[N]u8 и [N]u8. Берем тип элемента.
    const T = @TypeOf(bytes[0]);
    const bit_width = @bitSizeOf(T);

    return getBit(bytes[global_bit_index / bit_width], global_bit_index % bit_width);
}

/// Устанавливает бит в массиве, слайсе или указателе на массив.
pub inline fn setBitInArray(bytes: anytype, global_bit_index: usize, value: bool) void {
    const T = @TypeOf(bytes[0]);
    const bit_width = @bitSizeOf(T);

    const element_idx = global_bit_index / bit_width;
    const bit_offset = global_bit_index % bit_width;

    bytes[element_idx] = setBit(bytes[element_idx], bit_offset, value);
}

/// Smart-casts a value to type T.
pub fn as(comptime T: type, value: anytype) T {
    const In = @TypeOf(value);
    const in_info = @typeInfo(In);
    const out_info = @typeInfo(T);
    if (in_info == .int and out_info == .float) {
        return @floatFromInt(value);
    } else if (in_info == .float and out_info == .int) {
        return @intFromFloat(value);
    } else if (in_info == .float and out_info == .float) {
        return @floatCast(value);
    } else if (in_info == .int and out_info == .int) {
        return @intCast(value);
    } else if (in_info == .pointer and out_info == .pointer) {
        return @ptrCast(value);
    } else if (in_info == .bool and out_info == .int) {
        return @intFromBool(value);
    } else {
        // @compileLog("Incompatible types: {} -> {}", .{ in_info, out_info });
    }
    return @as(T, value);
}

pub fn makeSeed(sample_idx: u64, epoch: u64) [4]u64 {
    const fixed_scrambler = 0x9E3779B97F4A7C15;
    var seed: [4]u64 = undefined;
    seed[0] = sample_idx *% fixed_scrambler;
    seed[1] = epoch *% fixed_scrambler;
    seed[2] = seed[0] ^ seed[1];
    seed[3] = seed[0] +% seed[1];
    return seed;
}
