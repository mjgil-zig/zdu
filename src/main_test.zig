const builtin = @import("builtin");
const std = @import("std");
const mem = std.mem;
const vaxis = @import("vaxis");
const vxfw = vaxis.vxfw;
const zdu = @import("zdu");
const Cache = @import("Cache.zig");
const Scan = @import("Scan.zig");
const Model = @import("Model.zig").Model;
const Cli = @import("Cli.zig");

const parseArgs = Cli.parseArgs;
const main = Cli.main;

fn testEventContext(allocator: mem.Allocator, io: std.Io) vxfw.EventContext {
    return .{
        .io = io,
        .alloc = allocator,
        .cmds = .empty,
        .quit = false,
        .redraw = false,
    };
}

fn findEntryIndex(model: *Model, name: []const u8) ?usize {
    for (model.entries, 0..) |entry, idx| {
        if (mem.eql(u8, entry.name, name)) return idx;
    }
    return null;
}

fn findFirstDirIndex(model: *Model) ?usize {
    for (model.entries, 0..) |entry, idx| {
        if (entry.is_dir and entry.role == .item) return idx;
    }
    return null;
}

fn finishLoading(model: *Model, allocator: mem.Allocator, io: std.Io) !void {
    while (model.loading != null or model.deletion != null) {
        if (model.deletion != null) try io.sleep(.fromMilliseconds(1), .awake);
        var ctx = testEventContext(allocator, io);
        defer ctx.cmds.deinit(allocator);
        try model.handleEvent(&ctx, .tick);
    }
}

test "navigateInto adds parent entry and navigateUp restores cwd" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const io = std.testing.io;
    const model = try Model.init(io, arena.allocator(), ".");
    defer model.deinit();

    const root_cwd = try arena.allocator().dupe(u8, model.cwd);
    const dir_idx = findFirstDirIndex(model) orelse return error.SkipZigTest;

    try std.testing.expectEqual(Model.EntryRole.summary, model.entries[0].role);
    try std.testing.expectEqualStrings("", model.entries[0].name);
    try std.testing.expectEqual(@as(usize, 1), model.selected);
    const root_size = model.entries[0].size;

    model.selected = dir_idx;
    try model.navigateInto();
    try finishLoading(model, arena.allocator(), io);

    try std.testing.expect(model.parent != null);
    try std.testing.expectEqual(Model.EntryRole.parent, model.entries[0].role);
    try std.testing.expectEqualStrings("..", model.entries[0].name);
    try std.testing.expectEqual(root_size, model.entries[0].size);
    try std.testing.expect(findEntryIndex(model, "..") == 0);
    try std.testing.expectEqual(@as(usize, 1), model.selected);

    try model.navigateUp();
    try std.testing.expect(model.parent == null);
    try std.testing.expectEqualStrings(root_cwd, model.cwd);
}

test "backspace navigates up when parent exists" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const io = std.testing.io;
    const model = try Model.init(io, arena.allocator(), ".");
    defer model.deinit();

    const dir_idx = findFirstDirIndex(model) orelse return error.SkipZigTest;
    model.selected = dir_idx;
    try model.navigateInto();
    try finishLoading(model, arena.allocator(), io);

    var ctx = testEventContext(arena.allocator(), io);
    defer ctx.cmds.deinit(arena.allocator());

    try model.handleEvent(&ctx, .{ .key_press = .{ .codepoint = vaxis.Key.backspace } });

    try std.testing.expect(model.parent == null);
    try std.testing.expect(ctx.redraw);
}

test "backspace quits when at root" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const io = std.testing.io;
    const model = try Model.init(io, arena.allocator(), ".");
    defer model.deinit();

    var ctx = testEventContext(arena.allocator(), io);
    defer ctx.cmds.deinit(arena.allocator());

    try model.handleEvent(&ctx, .{ .key_press = .{ .codepoint = vaxis.Key.backspace } });

    try std.testing.expect(ctx.quit);
}

test "left arrow at root does not quit" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const io = std.testing.io;
    const model = try Model.init(io, arena.allocator(), ".");
    defer model.deinit();

    var ctx = testEventContext(arena.allocator(), io);
    defer ctx.cmds.deinit(arena.allocator());

    try model.handleEvent(&ctx, .{ .key_press = .{ .codepoint = vaxis.Key.left } });

    try std.testing.expect(!ctx.quit);
    try std.testing.expect(!ctx.redraw);
    try std.testing.expect(model.parent == null);
}

test "left arrow navigates up when parent exists" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const io = std.testing.io;
    const model = try Model.init(io, arena.allocator(), ".");
    defer model.deinit();

    const dir_idx = findFirstDirIndex(model) orelse return error.SkipZigTest;
    model.selected = dir_idx;
    try model.navigateInto();
    try finishLoading(model, arena.allocator(), io);

    var ctx = testEventContext(arena.allocator(), io);
    defer ctx.cmds.deinit(arena.allocator());

    try model.handleEvent(&ctx, .{ .key_press = .{ .codepoint = vaxis.Key.left } });

    try std.testing.expect(model.parent == null);
    try std.testing.expect(ctx.redraw);
    try std.testing.expect(!ctx.quit);
}

test "enter on parent entry navigates up" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const io = std.testing.io;
    const model = try Model.init(io, arena.allocator(), ".");
    defer model.deinit();

    const dir_idx = findFirstDirIndex(model) orelse return error.SkipZigTest;
    model.selected = dir_idx;
    try model.navigateInto();
    try finishLoading(model, arena.allocator(), io);

    model.selected = findEntryIndex(model, "..") orelse return error.SkipZigTest;

    var ctx = testEventContext(arena.allocator(), io);
    defer ctx.cmds.deinit(arena.allocator());

    try model.handleEvent(&ctx, .{ .key_press = .{ .codepoint = vaxis.Key.enter } });

    try std.testing.expect(model.parent == null);
    try std.testing.expect(ctx.redraw);
}

test "selection scrolling follows the viewport" {
    var entries = [_]Model.Entry{
        .{ .name = "", .path = "", .size = 0, .is_dir = false },
        .{ .name = "", .path = "", .size = 0, .is_dir = false },
        .{ .name = "", .path = "", .size = 0, .is_dir = false },
        .{ .name = "", .path = "", .size = 0, .is_dir = false },
        .{ .name = "", .path = "", .size = 0, .is_dir = false },
        .{ .name = "", .path = "", .size = 0, .is_dir = false },
    };
    var model: Model = .{
        .io = std.testing.io,
        .allocator = std.testing.allocator,
        .cwd = "",
    };
    model.entries = entries[0..];

    model.selected = 4;
    model.ensureSelectionVisible(3);
    try std.testing.expectEqual(@as(usize, 2), model.scroll_offset);

    model.selected = 1;
    model.ensureSelectionVisible(3);
    try std.testing.expectEqual(@as(usize, 1), model.scroll_offset);
}

test "root summary stays sticky while long root list scrolls" {
    var entries = [_]Model.Entry{
        .{ .name = @constCast(""), .path = @constCast("/tmp/root"), .size = 100, .file_count = 5, .dir_count = 1, .is_dir = true, .role = .summary },
        .{ .name = @constCast("a"), .path = null, .size = 10, .is_dir = true },
        .{ .name = @constCast("b"), .path = null, .size = 9, .is_dir = true },
        .{ .name = @constCast("c"), .path = null, .size = 8, .is_dir = true },
        .{ .name = @constCast("d"), .path = null, .size = 7, .is_dir = true },
        .{ .name = @constCast("e"), .path = null, .size = 6, .is_dir = true },
    };
    var model: Model = .{
        .io = std.testing.io,
        .allocator = std.testing.allocator,
        .cwd = @constCast("/tmp/root"),
        .entries = entries[0..],
        .selected = 5,
    };

    model.ensureSelectionVisible(3);
    model.last_visible_rows = 2;

    try std.testing.expect(model.hasStickyRootSummary());
    try std.testing.expectEqual(@as(usize, 4), model.firstScrollableEntryIndex());
    try std.testing.expectEqual(@as(?usize, null), model.entryIndexForMouseRow(2));
    try std.testing.expectEqual(@as(?usize, 4), model.entryIndexForMouseRow(3));
    try std.testing.expect(model.firstScrollableEntryIndex() != 0);
}

test "directory size xattr round trip" {
    if (builtin.os.tag != .linux and builtin.os.tag != .macos and builtin.os.tag != .windows) return error.SkipZigTest;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const dir_path = try std.fs.path.join(std.testing.allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    defer std.testing.allocator.free(dir_path);

    Cache.writeCachedDirSize(dir_path, 1234, 60, std.testing.allocator);
    const cached = Scan.readCachedDirSize(dir_path, std.testing.allocator);

    if (cached == null) return error.SkipZigTest;
    try std.testing.expectEqual(@as(?u64, 1234), cached);

    Cache.clearCachedDirSize(dir_path, std.testing.allocator);
}

test "Windows ADS relative paths get explicit current-directory prefix" {
    try std.testing.expect(Cache.windowsPathNeedsDotPrefix("relative"));
    try std.testing.expect(Cache.windowsPathNeedsDotPrefix("relative\\path"));
    try std.testing.expect(!Cache.windowsPathNeedsDotPrefix("."));
    try std.testing.expect(!Cache.windowsPathNeedsDotPrefix(".."));
    try std.testing.expect(!Cache.windowsPathNeedsDotPrefix("C:\\absolute"));
    try std.testing.expect(!Cache.windowsPathNeedsDotPrefix("/absolute"));
    try std.testing.expect(!Cache.windowsPathNeedsDotPrefix("\\\\server\\share"));
}

test "Windows ADS path helper appends named data stream suffix" {
    if (builtin.os.tag != .windows) return error.SkipZigTest;

    const base_ascii = "C:\\tmp\\zdu-dir";
    var base: [base_ascii.len]u16 = undefined;
    for (base_ascii, 0..) |ch, idx| base[idx] = ch;

    var buf: [256]u16 = undefined;
    const ads_path = Cache.windowsMakeAdsPathW(buf[0..], base[0..], Cache.dir_stats_xattr_name) orelse return error.SkipZigTest;

    try zduTestExpectUtf16AsciiEqual(
        "C:\\tmp\\zdu-dir:user.zdu.dir_stats.v3:$DATA",
        ads_path[0.."C:\\tmp\\zdu-dir:user.zdu.dir_stats.v3:$DATA".len],
    );
}

test "Windows ADS cache round trip works by path and directory handle" {
    if (builtin.os.tag != .windows) return error.SkipZigTest;

    const allocator = std.testing.allocator;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.createDirPath(std.testing.io, "root");

    const root_path = try zduTestTmpPath(allocator, &tmp, "root");
    defer allocator.free(root_path);

    Cache.clearCachedDirStats(root_path, allocator);

    const written: Model.DirStats = .{ .size = 4321, .file_count = 7, .dir_count = 3 };
    Cache.writeCachedDirStats(root_path, written, 60, allocator);

    const by_path = Cache.readCachedDirStats(root_path, allocator) orelse return error.SkipZigTest;
    try std.testing.expectEqual(written.size, by_path.size);
    try std.testing.expectEqual(written.file_count, by_path.file_count);
    try std.testing.expectEqual(written.dir_count, by_path.dir_count);

    var dir = std.Io.Dir.cwd().openDir(std.testing.io, root_path, .{ .iterate = true }) catch return error.SkipZigTest;
    defer dir.close(std.testing.io);

    const by_handle = Cache.readCachedDirStatsFd(dir) orelse return error.SkipZigTest;
    try std.testing.expectEqual(written.size, by_handle.size);
    try std.testing.expectEqual(written.file_count, by_handle.file_count);
    try std.testing.expectEqual(written.dir_count, by_handle.dir_count);

    Cache.clearCachedDirStats(root_path, allocator);
    try std.testing.expect(Cache.readCachedDirStats(root_path, allocator) == null);
}

test "Windows cold ADS cache writes preserve directory mtime and known TUI totals" {
    if (builtin.os.tag != .windows) return error.SkipZigTest;

    const kernel32 = struct {
        extern "kernel32" fn CreateFileW([*:0]const u16, u32, u32, ?*anyopaque, u32, u32, ?std.os.windows.HANDLE) std.os.windows.HANDLE;
        extern "kernel32" fn CloseHandle(std.os.windows.HANDLE) c_int;
        extern "kernel32" fn SetFileTime(std.os.windows.HANDLE, ?*const std.os.windows.FILETIME, ?*const std.os.windows.FILETIME, ?*const std.os.windows.FILETIME) c_int;
    };
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "child");
    const payload = [_]u8{'x'} ** 8192;
    try zduTestWriteFile(&tmp, "child/payload", &payload);

    const root_path = try zduTestTmpPath(allocator, &tmp, "");
    defer allocator.free(root_path);
    const child_path = try zduTestTmpPath(allocator, &tmp, "child");
    defer allocator.free(child_path);
    const child_path_w = try std.unicode.wtf8ToWtf16LeAllocZ(allocator, child_path);
    defer allocator.free(child_path_w);
    {
        // FILE_WRITE_ATTRIBUTES, share all, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS.
        const handle = kernel32.CreateFileW(child_path_w, 0x100, 7, null, 3, 0x02000000, null);
        try std.testing.expect(@intFromPtr(handle) != std.math.maxInt(usize));
        defer _ = kernel32.CloseHandle(handle);
        // An old write time makes an accidental timestamp update visible even
        // on a filesystem that coalesces changes within a clock tick.
        const old_time: std.os.windows.FILETIME = .{ .dwLowDateTime = 0, .dwHighDateTime = 0x01d60000 };
        try std.testing.expect(kernel32.SetFileTime(handle, null, null, &old_time) != 0);
    }
    const before = try tmp.dir.statFile(io, "child", .{});
    try std.testing.expect(Cache.readCachedDirStats(child_path, allocator) == null);

    const model = try Model.initLoadingWithOptions(io, allocator, root_path, .{ .refresh_cache = true });
    defer model.deinit();
    try finishLoading(model, allocator, io);
    const after = try tmp.dir.statFile(io, "child", .{});
    try std.testing.expectEqual(before.mtime.nanoseconds, after.mtime.nanoseconds);
    const cached = Cache.readCachedDirStats(child_path, allocator) orelse return error.TestUnexpectedResult;
    const child = model.entries[findEntryIndex(model, "child") orelse return error.TestUnexpectedResult];
    try std.testing.expect(child.known and model.entries[0].known);
    try std.testing.expect(cached.size > 0);
    try std.testing.expectEqual(cached.size, child.size);
    try std.testing.expectEqual(cached.size, model.entries[0].size);
}

test "Windows ADS cache falls back to legacy v2 size stream" {
    if (builtin.os.tag != .windows) return error.SkipZigTest;

    const allocator = std.testing.allocator;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.createDirPath(std.testing.io, "root");

    const root_path = try zduTestTmpPath(allocator, &tmp, "root");
    defer allocator.free(root_path);

    const now = Cache.currentTimestampSeconds() orelse return error.SkipZigTest;

    var legacy_record: [16]u8 = undefined;
    zduTestEncodeCacheRecord(&legacy_record, 9876, now + 60);

    Cache.clearCachedDirStats(root_path, allocator);
    if (!Cache.windowsWriteAds(root_path, Cache.dir_size_xattr_name, legacy_record[0..], allocator)) return error.SkipZigTest;

    const cached = Cache.readCachedDirStats(root_path, allocator) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(@as(u64, 9876), cached.size);
    try std.testing.expectEqual(@as(u64, 0), cached.file_count);
    try std.testing.expectEqual(@as(u64, 0), cached.dir_count);
}

test "Windows ADS cache rejects wrong-length stats stream" {
    if (builtin.os.tag != .windows) return error.SkipZigTest;

    const allocator = std.testing.allocator;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.createDirPath(std.testing.io, "root");

    const root_path = try zduTestTmpPath(allocator, &tmp, "root");
    defer allocator.free(root_path);

    Cache.clearCachedDirStats(root_path, allocator);

    var malformed_record: [31]u8 = undefined;
    @memset(malformed_record[0..], 0xaa);
    if (!Cache.windowsWriteAds(root_path, Cache.dir_stats_xattr_name, malformed_record[0..], allocator)) return error.SkipZigTest;

    try std.testing.expect(Cache.readCachedDirStats(root_path, allocator) == null);
}

test "mouse clicks outside the visible list are ignored" {
    var entries = [_]Model.Entry{
        .{ .name = @constCast("file"), .path = @constCast("/tmp/file"), .size = 1, .is_dir = false },
    };
    var model: Model = .{
        .io = std.testing.io,
        .allocator = std.testing.allocator,
        .cwd = "",
        .entries = entries[0..],
        .last_visible_rows = 1,
    };

    var ctx = testEventContext(std.testing.allocator, std.testing.io);
    defer ctx.cmds.deinit(std.testing.allocator);

    try model.handleEvent(&ctx, .{ .mouse = .{
        .type = .press,
        .button = .left,
        .row = 0,
        .col = 0,
        .mods = .{},
    } });
    try std.testing.expect(!ctx.redraw);

    try model.handleEvent(&ctx, .{ .mouse = .{
        .type = .press,
        .button = .left,
        .row = 5,
        .col = 0,
        .mods = .{},
    } });
    try std.testing.expect(!ctx.redraw);
}

test "root summary row is not clickable" {
    var entries = [_]Model.Entry{
        .{ .name = @constCast(""), .path = @constCast("/tmp"), .size = 10, .is_dir = true, .role = .summary },
        .{ .name = @constCast("child"), .path = @constCast("/tmp/child"), .size = 1, .is_dir = true },
    };
    var model: Model = .{
        .io = std.testing.io,
        .allocator = std.testing.allocator,
        .cwd = "",
        .entries = entries[0..],
        .selected = 1,
        .last_visible_rows = 2,
    };

    var ctx = testEventContext(std.testing.allocator, std.testing.io);
    defer ctx.cmds.deinit(std.testing.allocator);

    try model.handleEvent(&ctx, .{ .mouse = .{
        .type = .press,
        .button = .left,
        .row = 2,
        .col = 0,
        .mods = .{},
    } });

    try std.testing.expectEqual(@as(usize, 1), model.selected);
    try std.testing.expect(!ctx.redraw);
}

test "mouse motion uses pointer only for selectable rows" {
    var entries = [_]Model.Entry{
        .{ .name = @constCast(""), .path = @constCast("/tmp"), .size = 10, .is_dir = true, .role = .summary },
        .{ .name = @constCast("child"), .path = @constCast("/tmp/child"), .size = 1, .is_dir = true },
    };
    var model: Model = .{
        .io = std.testing.io,
        .allocator = std.testing.allocator,
        .cwd = "",
        .entries = entries[0..],
        .last_visible_rows = 2,
    };

    var ctx = testEventContext(std.testing.allocator, std.testing.io);
    defer ctx.cmds.deinit(std.testing.allocator);

    try model.handleEvent(&ctx, .{ .mouse = .{
        .type = .motion,
        .button = .none,
        .row = 2,
        .col = 0,
        .mods = .{},
    } });
    try std.testing.expectEqual(vaxis.Mouse.Shape.default, ctx.cmds.items[0].set_mouse_shape);

    try model.handleEvent(&ctx, .{ .mouse = .{
        .type = .motion,
        .button = .none,
        .row = 3,
        .col = 0,
        .mods = .{},
    } });
    try std.testing.expectEqual(vaxis.Mouse.Shape.pointer, ctx.cmds.items[1].set_mouse_shape);
}

test "down key skips root summary row" {
    var entries = [_]Model.Entry{
        .{ .name = @constCast(""), .path = @constCast("/tmp"), .size = 10, .is_dir = true, .role = .summary },
        .{ .name = @constCast("child"), .path = @constCast("/tmp/child"), .size = 1, .is_dir = true },
    };
    var model: Model = .{
        .io = std.testing.io,
        .allocator = std.testing.allocator,
        .cwd = "",
        .entries = entries[0..],
        .selected = 0,
    };

    var ctx = testEventContext(std.testing.allocator, std.testing.io);
    defer ctx.cmds.deinit(std.testing.allocator);

    try model.handleEvent(&ctx, .{ .key_press = .{ .codepoint = vaxis.Key.down } });
    try std.testing.expectEqual(@as(usize, 1), model.selected);
    try std.testing.expect(ctx.redraw);
}

test "down key on an empty list does not underflow" {
    var model: Model = .{
        .io = std.testing.io,
        .allocator = std.testing.allocator,
        .cwd = "",
    };

    var ctx = testEventContext(std.testing.allocator, std.testing.io);
    defer ctx.cmds.deinit(std.testing.allocator);

    try model.handleEvent(&ctx, .{ .key_press = .{ .codepoint = vaxis.Key.down } });
    try std.testing.expectEqual(@as(usize, 0), model.selected);
    try std.testing.expect(ctx.redraw);
}

test "deletion refreshes the directory and invalidates caches above the starting view" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    try tmp.dir.createDirPath(io, "view");
    try zduTestWriteFile(&tmp, "view/victim", "disposable");
    const root = try std.fs.path.join(allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    defer allocator.free(root);
    const view = try std.fs.path.join(allocator, &.{ root, "view" });
    defer allocator.free(view);
    Cache.writeCachedDirStats(root, .{ .size = 42 }, 60, allocator);
    if (Cache.readCachedDirStats(root, allocator) == null) return error.SkipZigTest;

    const model = try Model.init(io, allocator, view);
    defer model.deinit();
    model.selected = findEntryIndex(model, "victim").?;
    try model.deleteSelected();
    try model.confirmDelete();
    try finishLoading(model, allocator, io);
    try std.testing.expectEqual(@as(?[]const u8, null), model.status);
    try std.testing.expect(findEntryIndex(model, "victim") == null);
    try std.testing.expect(Cache.readCachedDirStats(root, allocator) == null);
    try std.testing.expectEqual(@as(u64, 0), (try zduTestRequireCachedStats(view, allocator)).size);
}

test "uppercase Y confirms delete" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try zduTestWriteFile(&tmp, "victim.txt", "delete me");

    const root_path = try std.fs.path.join(std.testing.allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    defer std.testing.allocator.free(root_path);

    const victim_path = try std.fs.path.join(std.testing.allocator, &.{ root_path, "victim.txt" });
    defer std.testing.allocator.free(victim_path);

    const model = try Model.init(std.testing.io, std.testing.allocator, root_path);
    defer model.deinit();

    model.selected = findEntryIndex(model, "victim.txt") orelse return error.SkipZigTest;
    try model.deleteSelected();
    try std.testing.expect(model.confirm_delete != null);

    var ctx = testEventContext(std.testing.allocator, std.testing.io);
    defer ctx.cmds.deinit(std.testing.allocator);

    model.confirm_delete.?.fully_shown = true;
    try model.handleEvent(&ctx, .{ .key_press = .{ .codepoint = 'Y', .text = "Y" } });
    try std.testing.expect(ctx.redraw);
    try finishLoading(model, std.testing.allocator, std.testing.io);

    try std.testing.expect(model.confirm_delete == null);
    try std.testing.expect(ctx.redraw);
    try std.testing.expect(findEntryIndex(model, "victim.txt") == null);
    try std.testing.expectError(error.FileNotFound, std.Io.Dir.cwd().statFile(std.testing.io, victim_path, .{}));
}

test "a macOS delete ACL is checked before removing siblings" {
    if (builtin.os.tag != .macos) return error.SkipZigTest;
    const Removal = @import("Removal.zig");
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "target");
    try zduTestWriteFile(&tmp, "target/ordinary", "keep");
    try zduTestWriteFile(&tmp, "target/protected", "keep");
    const root = try std.fs.path.join(allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    defer allocator.free(root);
    const protected = try std.fs.path.join(allocator, &.{ root, "target", "protected" });
    defer allocator.free(protected);
    const user = try std.process.run(allocator, io, .{ .argv = &.{ "/usr/bin/id", "-un" } });
    defer allocator.free(user.stdout);
    defer allocator.free(user.stderr);
    const acl = try std.fmt.allocPrint(allocator, "{s} deny delete", .{std.mem.trim(u8, user.stdout, "\r\n")});
    defer allocator.free(acl);
    const chmod = try std.process.run(allocator, io, .{ .argv = &.{ "/bin/chmod", "+a", acl, protected } });
    defer allocator.free(chmod.stdout);
    defer allocator.free(chmod.stderr);
    try std.testing.expect(chmod.term == .exited and chmod.term.exited == 0);
    defer {
        if (std.process.run(allocator, io, .{ .argv = &.{ "/bin/chmod", "-N", protected } })) |result| {
            allocator.free(result.stdout);
            allocator.free(result.stderr);
        } else |_| {}
    }
    var progress: Removal.Progress = .{};
    const expected = try tmp.dir.statFile(io, "target", .{});
    try std.testing.expectError(error.DeleteAclDenied, Removal.run(io, tmp.dir, root, "target", expected, &progress));
    try std.testing.expectEqual(@as(usize, 0), progress.removed.load(.monotonic));
    _ = try tmp.dir.statFile(io, "target/ordinary", .{});
}

test "deletion rejects a replaced confirmation target" {
    const Removal = @import("Removal.zig");
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try zduTestWriteFile(&tmp, "selected", "old");
    const root = try std.fs.path.join(allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    defer allocator.free(root);
    const expected = try tmp.dir.statFile(io, "selected", .{});
    try std.Io.Dir.rename(tmp.dir, "selected", tmp.dir, "parked", io);
    try zduTestWriteFile(&tmp, "selected", "replacement");
    var progress: Removal.Progress = .{};
    try std.testing.expectError(error.TargetChanged, Removal.run(io, tmp.dir, root, "selected", expected, &progress));
    _ = try tmp.dir.statFile(io, "selected", .{});
}

test "a same-generation refresh cannot restore invalidated measured bytes" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = std.testing.io;
    const dir = try tmp.dir.openDir(io, ".", .{ .iterate = true });
    defer dir.close(io);
    const before = Cache.generation(dir);
    if (!Cache.publish(dir, .{}, 60, before)) return error.SkipZigTest;
    try std.testing.expect(Cache.invalidate(dir, io));
    try std.testing.expect(Cache.publish(dir, .{}, 60, Cache.generation(dir)));
    try std.testing.expect(!Cache.publish(dir, .{ .size = 4096 }, 60, before));
    try std.testing.expectEqual(@as(u64, 0), Cache.readCachedDirStatsFd(dir).?.size);
}

test "a changed child makes the initial directory summary unknown" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    try tmp.dir.createDirPath(io, "child");
    const root = try std.fs.path.join(allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    defer allocator.free(root);
    const model = try Model.initLoadingWithOptions(io, allocator, root, .{});
    defer model.deinit();
    while (try model.advanceLoadingStep()) {}
    try zduTestWriteFile(&tmp, "child/new", "new bytes");
    try model.advanceLoading();
    try std.testing.expect(!model.entries[0].known);
    try std.testing.expect(!model.entries[findEntryIndex(model, "child").?].known);
}

test "Windows detects a changed child even when the directory stat still matches" {
    if (builtin.os.tag != .windows) return error.SkipZigTest;

    const io = std.testing.io;
    const allocator = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "child");
    const root = try zduTestTmpPath(allocator, &tmp, "");
    defer allocator.free(root);
    const model = try Model.initLoadingWithOptions(io, allocator, root, .{ .refresh_cache = true });
    defer model.deinit();
    while (try model.advanceLoadingStep()) {}
    const child_index = findEntryIndex(model, "child") orelse return error.TestUnexpectedResult;
    try std.testing.expect(model.entries[child_index].known);
    try std.testing.expectEqual(@as(u64, 0), model.entries[child_index].size);

    try zduTestWriteFile(&tmp, "child/new", "new bytes");
    // Force the stored stats to match the current stats, as they would when
    // NTFS coalesces timestamps. Keep the listing captured before the scan.
    model.loading.?.measured = try model.loading.?.root_dir.stat(io);
    model.entries[child_index].measured = try tmp.dir.statFile(io, "child", .{ .follow_symlinks = false });
    try model.advanceLoading();
    try std.testing.expect(!model.entries[0].known);
    try std.testing.expect(!model.entries[findEntryIndex(model, "child").?].known);
}

test "computeDirSize counts allocated bytes for sparse files" {
    if ((builtin.os.tag != .linux and builtin.os.tag != .macos) or !builtin.link_libc) return error.SkipZigTest;
    // APFS does not expose reliable per-file block allocation info via st_blocks,
    // so we cannot distinguish allocated bytes from apparent size on macOS.
    if (builtin.os.tag == .macos) return error.SkipZigTest;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    {
        var sparse = try tmp.dir.createFile(std.testing.io, "sparse.bin", .{});
        defer sparse.close(std.testing.io);
        try sparse.setLength(std.testing.io, 1024 * 1024 * 1024);
        try sparse.writeStreamingAll(std.testing.io, &[_]u8{0});
    }

    const root_path = try std.fs.path.join(std.testing.allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    defer std.testing.allocator.free(root_path);
    const sparse_path = try std.fs.path.join(std.testing.allocator, &.{ root_path, "sparse.bin" });
    defer std.testing.allocator.free(sparse_path);

    const size = Model.computeDirSize(root_path, std.testing.allocator, std.testing.io, 0);
    const stat = try std.Io.Dir.cwd().statFile(std.testing.io, sparse_path, .{});

    try std.testing.expectEqual(@as(u64, 1024 * 1024 * 1024), stat.size);
    try std.testing.expect(size > 0);
    try std.testing.expect(size < stat.size);
}

test "parseArgs: --help" {
    const args = &[_][]const u8{ "zdu", "--help" };
    const config = try parseArgs(args);
    try std.testing.expect(config.help);
}

test "parseArgs: -h" {
    const args = &[_][]const u8{ "zdu", "-h" };
    const config = try parseArgs(args);
    try std.testing.expect(config.help);
}

test "parseArgs: --version" {
    const args = &[_][]const u8{ "zdu", "--version" };
    const config = try parseArgs(args);
    try std.testing.expect(config.version);
}

test "parseArgs: -v" {
    const args = &[_][]const u8{ "zdu", "-v" };
    const config = try parseArgs(args);
    try std.testing.expect(config.version);
}

test "parseArgs: --cache-ttl defaults to 60s" {
    const args = &[_][]const u8{ "zdu", "--cache-ttl" };
    const config = try parseArgs(args);
    try std.testing.expectEqual(@as(u64, 60), config.cache_ttl_seconds);
}

test "parseArgs: --cache-ttl with value" {
    const args = &[_][]const u8{ "zdu", "--cache-ttl", "300" };
    const config = try parseArgs(args);
    try std.testing.expectEqual(@as(u64, 300), config.cache_ttl_seconds);
}

test "parseArgs: --cache-ttl with non-numeric next arg defaults to 60s" {
    const args = &[_][]const u8{ "zdu", "--cache-ttl", "/tmp" };
    const config = try parseArgs(args);
    try std.testing.expectEqual(@as(u64, 60), config.cache_ttl_seconds);
    try std.testing.expectEqualStrings("/tmp", config.cwd);
}

test "parseArgs: full example" {
    const args = &[_][]const u8{ "zdu", "--no-tui", "--cache-ttl", "120", "/home/user" };
    const config = try parseArgs(args);
    try std.testing.expect(config.no_tui);
    try std.testing.expectEqual(@as(u64, 120), config.cache_ttl_seconds);
    try std.testing.expectEqualStrings("/home/user", config.cwd);
}

test "parseArgs: --refresh-cache" {
    const args = &[_][]const u8{ "zdu", "--no-tui", "--refresh-cache", "--cache-ttl", "1800", "/home/user" };
    const config = try parseArgs(args);
    try std.testing.expect(config.no_tui);
    try std.testing.expect(config.refresh_cache);
    try std.testing.expectEqual(@as(u64, 1800), config.cache_ttl_seconds);
    try std.testing.expectEqualStrings("/home/user", config.cwd);
}

test "parseArgs: --parallel and --jobs" {
    const args = &[_][]const u8{ "zdu", "--no-tui", "--parallel", "--jobs", "8", "/home/user" };
    const config = try parseArgs(args);
    try std.testing.expect(config.no_tui);
    try std.testing.expect(config.parallel);
    try std.testing.expectEqual(@as(usize, 8), config.num_threads);
    try std.testing.expectEqualStrings("/home/user", config.cwd);
}

test "parseArgs: refresh cache parallel and jobs apply to TUI" {
    const args = &[_][]const u8{ "zdu", "--refresh-cache", "--parallel", "--jobs", "3", "--cache-ttl", "1800", "/home/user" };
    const config = try parseArgs(args);
    try std.testing.expect(!config.no_tui);
    try std.testing.expect(config.refresh_cache);
    try std.testing.expect(config.parallel);
    try std.testing.expectEqual(@as(usize, 3), config.num_threads);
    try std.testing.expectEqual(@as(u64, 1800), config.cache_ttl_seconds);
    try std.testing.expectEqualStrings("/home/user", config.cwd);
}

test "parseArgs: -j implies parallel" {
    const args = &[_][]const u8{ "zdu", "--no-tui", "-j", "4", "/home/user" };
    const config = try parseArgs(args);
    try std.testing.expect(config.no_tui);
    try std.testing.expect(config.parallel);
    try std.testing.expectEqual(@as(usize, 4), config.num_threads);
    try std.testing.expectEqualStrings("/home/user", config.cwd);
}

test "parseArgs: --format json" {
    const args = &[_][]const u8{ "zdu", "--no-tui", "--format", "json", "/home/user" };
    const config = try parseArgs(args);
    try std.testing.expect(config.no_tui);
    try std.testing.expectEqual(zdu.Format.json, config.format);
    try std.testing.expectEqualStrings("/home/user", config.cwd);
}

test "parseArgs: --format human" {
    const args = &[_][]const u8{ "zdu", "--no-tui", "--format", "human", "/home/user" };
    const config = try parseArgs(args);
    try std.testing.expect(config.no_tui);
    try std.testing.expectEqual(zdu.Format.human, config.format);
}

test "parseArgs: --max-depth" {
    const args = &[_][]const u8{ "zdu", "--no-tui", "--max-depth", "2", "/home/user" };
    const config = try parseArgs(args);
    try std.testing.expect(config.no_tui);
    try std.testing.expectEqual(@as(?usize, 2), config.max_depth);
}

test "parseArgs: --show-hidden" {
    const args = &[_][]const u8{ "zdu", "--no-tui", "--show-hidden", "/home/user" };
    const config = try parseArgs(args);
    try std.testing.expect(config.no_tui);
    try std.testing.expect(config.show_hidden);
}

test "parseArgs: --summarize" {
    const args = &[_][]const u8{ "zdu", "--no-tui", "--summarize", "/home/user" };
    const config = try parseArgs(args);
    try std.testing.expect(config.no_tui);
    try std.testing.expect(config.summarize);
}

test "parseArgs: hard-link counting defaults and switches" {
    const default_config = try parseArgs(&[_][]const u8{"zdu"});
    try std.testing.expect(default_config.count_links);

    const short_config = try parseArgs(&[_][]const u8{ "zdu", "-l" });
    try std.testing.expect(short_config.count_links);

    const long_config = try parseArgs(&[_][]const u8{ "zdu", "--count-links" });
    try std.testing.expect(long_config.count_links);

    const deduplicated = try parseArgs(&[_][]const u8{ "zdu", "--no-tui", "--no-count-links" });
    try std.testing.expect(!deduplicated.count_links);
}

test "parallel scan tasks are sorted by cached file count" {
    var tasks = [_]Scan.ParallelScanTask{
        .{ .path = @constCast("small"), .estimate_files = 1 },
        .{ .path = @constCast("large"), .estimate_files = 10 },
        .{ .path = @constCast("middle"), .estimate_files = 5 },
    };

    Scan.sortParallelTasks(tasks[0..]);

    try std.testing.expectEqualStrings("large", tasks[0].path);
    try std.testing.expectEqualStrings("middle", tasks[1].path);
    try std.testing.expectEqualStrings("small", tasks[2].path);
}

fn zduTestExpectUtf16AsciiEqual(expected: []const u8, actual: []const u16) !void {
    try std.testing.expectEqual(expected.len, actual.len);
    for (expected, 0..) |ch, idx| {
        try std.testing.expectEqual(@as(u16, ch), actual[idx]);
    }
}

fn zduTestTmpPath(
    allocator: mem.Allocator,
    tmp: *std.testing.TmpDir,
    sub_path: []const u8,
) ![]u8 {
    return std.fs.path.join(allocator, &.{
        ".zig-cache",
        "tmp",
        tmp.sub_path[0..],
        sub_path,
    });
}

fn zduTestWriteFile(
    tmp: *std.testing.TmpDir,
    sub_path: []const u8,
    contents: []const u8,
) !void {
    var file = try tmp.dir.createFile(std.testing.io, sub_path, .{});
    defer file.close(std.testing.io);
    try file.writeStreamingAll(std.testing.io, contents);
}

fn zduTestRequireCachedSize(path: []const u8, allocator: mem.Allocator) !u64 {
    return Scan.readCachedDirSize(path, allocator) orelse error.TestUnexpectedResult;
}

fn zduTestRequireCachedStats(path: []const u8, allocator: mem.Allocator) !Model.DirStats {
    return Cache.readCachedDirStats(path, allocator) orelse error.TestUnexpectedResult;
}

fn zduTestEncodeCacheRecord(buf: *[16]u8, size: u64, expires_at: u64) void {
    std.mem.writeInt(u64, buf[0..8], size, .little);
    std.mem.writeInt(u64, buf[8..16], expires_at, .little);
}

fn zduTestEncodeStatsCacheRecord(buf: *[32]u8, stats: Model.DirStats, expires_at: u64) void {
    std.mem.writeInt(u64, buf[0..8], stats.size, .little);
    std.mem.writeInt(u64, buf[8..16], stats.file_count, .little);
    std.mem.writeInt(u64, buf[16..24], stats.dir_count, .little);
    std.mem.writeInt(u64, buf[24..32], expires_at, .little);
}

fn zduTestSetRawDirSizeXattr(
    path: []const u8,
    bytes: []const u8,
    allocator: mem.Allocator,
) !void {
    Cache.clearCachedDirStats(path, allocator);
    const path_z = try allocator.dupeZ(u8, path);
    defer allocator.free(path_z);

    switch (builtin.os.tag) {
        .linux => {
            const rc = std.os.linux.setxattr(
                path_z.ptr,
                Cache.dir_size_xattr_name,
                bytes.ptr,
                bytes.len,
                0,
            );
            if (std.os.linux.errno(rc) != .SUCCESS) return error.SkipZigTest;
        },
        .macos => {
            const rc = Cache.darwin_xattr.setxattr(
                path_z.ptr,
                Cache.dir_size_xattr_name,
                bytes.ptr,
                bytes.len,
                0,
                0,
            );
            if (std.c.errno(rc) != .SUCCESS) return error.SkipZigTest;
        },
        .windows => {
            if (!Cache.windowsWriteAds(path, Cache.dir_size_xattr_name, bytes, allocator)) return error.SkipZigTest;
        },
        else => return error.SkipZigTest,
    }
}

fn zduTestSetRawDirStatsXattr(
    path: []const u8,
    bytes: []const u8,
    allocator: mem.Allocator,
) !void {
    Cache.clearCachedDirStats(path, allocator);
    const path_z = try allocator.dupeZ(u8, path);
    defer allocator.free(path_z);

    switch (builtin.os.tag) {
        .linux => {
            const rc = std.os.linux.setxattr(
                path_z.ptr,
                Cache.dir_stats_xattr_name,
                bytes.ptr,
                bytes.len,
                0,
            );
            if (std.os.linux.errno(rc) != .SUCCESS) return error.SkipZigTest;
        },
        .macos => {
            const rc = Cache.darwin_xattr.setxattr(
                path_z.ptr,
                Cache.dir_stats_xattr_name,
                bytes.ptr,
                bytes.len,
                0,
                0,
            );
            if (std.c.errno(rc) != .SUCCESS) return error.SkipZigTest;
        },
        .windows => {
            if (!Cache.windowsWriteAds(path, Cache.dir_stats_xattr_name, bytes, allocator)) return error.SkipZigTest;
        },
        else => return error.SkipZigTest,
    }
}

test "loading writes each nested directory cache with that directory's own size" {
    switch (builtin.os.tag) {
        .linux, .macos, .windows => {},
        else => return error.SkipZigTest,
    }

    const allocator = std.testing.allocator;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.createDirPath(std.testing.io, "root/a/b");
    try tmp.dir.createDirPath(std.testing.io, "root/a/c");

    var b_bytes = [_]u8{'b'} ** 4096;
    var c_bytes = [_]u8{'c'} ** 8192;

    try zduTestWriteFile(&tmp, "root/a/b/file.dat", b_bytes[0..]);
    try zduTestWriteFile(&tmp, "root/a/c/file.dat", c_bytes[0..]);

    const root_path = try zduTestTmpPath(allocator, &tmp, "root");
    defer allocator.free(root_path);

    const a_path = try zduTestTmpPath(allocator, &tmp, "root/a");
    defer allocator.free(a_path);

    const b_path = try zduTestTmpPath(allocator, &tmp, "root/a/b");
    defer allocator.free(b_path);

    const c_path = try zduTestTmpPath(allocator, &tmp, "root/a/c");
    defer allocator.free(c_path);

    Cache.clearCachedDirSize(a_path, allocator);
    Cache.clearCachedDirSize(b_path, allocator);
    Cache.clearCachedDirSize(c_path, allocator);

    var model = try Model.initLoadingWithCache(std.testing.io, allocator, root_path, 0);
    defer model.deinit();

    while (model.loading != null) {
        try model.advanceLoading();
    }

    const a_cached = try zduTestRequireCachedSize(a_path, allocator);
    const b_cached = try zduTestRequireCachedSize(b_path, allocator);
    const c_cached = try zduTestRequireCachedSize(c_path, allocator);
    const a_stats = try zduTestRequireCachedStats(a_path, allocator);
    const b_stats = try zduTestRequireCachedStats(b_path, allocator);
    const c_stats = try zduTestRequireCachedStats(c_path, allocator);

    try std.testing.expect(b_cached > 0);
    try std.testing.expect(c_cached > 0);

    try std.testing.expect(a_cached > b_cached);
    try std.testing.expect(a_cached > c_cached);
    try std.testing.expectEqual(a_cached, b_cached + c_cached);
    try std.testing.expectEqual(@as(u64, 2), a_stats.file_count);
    try std.testing.expectEqual(@as(u64, 3), a_stats.dir_count);
    try std.testing.expectEqual(@as(u64, 1), b_stats.file_count);
    try std.testing.expectEqual(@as(u64, 1), b_stats.dir_count);
    try std.testing.expectEqual(@as(u64, 1), c_stats.file_count);
    try std.testing.expectEqual(@as(u64, 1), c_stats.dir_count);
}

test "scanRootStats refreshes v3 stats cache with file counts" {
    switch (builtin.os.tag) {
        .linux, .macos, .windows => {},
        else => return error.SkipZigTest,
    }

    const allocator = std.testing.allocator;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.createDirPath(std.testing.io, "root/a");
    try zduTestWriteFile(&tmp, "root/a/one.dat", &[_]u8{1});
    try zduTestWriteFile(&tmp, "root/a/two.dat", &[_]u8{ 2, 3 });

    const root_path = try zduTestTmpPath(allocator, &tmp, "root");
    defer allocator.free(root_path);
    const a_path = try zduTestTmpPath(allocator, &tmp, "root/a");
    defer allocator.free(a_path);

    Cache.clearCachedDirSize(root_path, allocator);
    Cache.clearCachedDirSize(a_path, allocator);

    const stats = try Scan.scanRootStats(std.testing.io, allocator, root_path, .{
        .cache_ttl_seconds = 1800,
        .refresh_cache = true,
    });

    try std.testing.expectEqual(@as(u64, 2), stats.file_count);
    try std.testing.expectEqual(@as(u64, 2), stats.dir_count);

    const root_cached = try zduTestRequireCachedStats(root_path, allocator);
    const a_cached = try zduTestRequireCachedStats(a_path, allocator);

    try std.testing.expectEqual(@as(u64, 2), root_cached.file_count);
    try std.testing.expectEqual(@as(u64, 2), root_cached.dir_count);
    try std.testing.expectEqual(@as(u64, 2), a_cached.file_count);
    try std.testing.expectEqual(@as(u64, 1), a_cached.dir_count);
}

test "dir stats xattr cache stores file counts and rejects expired or malformed records" {
    switch (builtin.os.tag) {
        .linux, .macos, .windows => {},
        else => return error.SkipZigTest,
    }

    const allocator = std.testing.allocator;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.createDirPath(std.testing.io, "root/d");

    const dir_path = try zduTestTmpPath(allocator, &tmp, "root/d");
    defer allocator.free(dir_path);

    Cache.clearCachedDirSize(dir_path, allocator);

    const written_stats: Model.DirStats = .{ .size = 1234, .file_count = 9, .dir_count = 2 };
    Cache.writeCachedDirStats(dir_path, written_stats, 60, allocator);

    const fresh = Cache.readCachedDirStats(dir_path, allocator) orelse return error.SkipZigTest;
    try std.testing.expectEqual(written_stats.size, fresh.size);
    try std.testing.expectEqual(written_stats.file_count, fresh.file_count);
    try std.testing.expectEqual(written_stats.dir_count, fresh.dir_count);

    var dir = std.Io.Dir.cwd().openDir(std.testing.io, dir_path, .{ .iterate = true }) catch return error.SkipZigTest;
    defer dir.close(std.testing.io);

    const fresh_fd = Cache.readCachedDirStatsFd(dir) orelse return error.SkipZigTest;
    try std.testing.expectEqual(written_stats.size, fresh_fd.size);
    try std.testing.expectEqual(written_stats.file_count, fresh_fd.file_count);
    try std.testing.expectEqual(written_stats.dir_count, fresh_fd.dir_count);

    const now = Cache.currentTimestampSeconds() orelse return error.SkipZigTest;

    var expired_record: [32]u8 = undefined;
    zduTestEncodeStatsCacheRecord(
        &expired_record,
        .{ .size = 5678, .file_count = 3, .dir_count = 1 },
        if (now == 0) 0 else now - 1,
    );

    try zduTestSetRawDirStatsXattr(dir_path, expired_record[0..], allocator);
    try std.testing.expect(Cache.readCachedDirStats(dir_path, allocator) == null);

    var malformed_record: [31]u8 = undefined;
    @memset(malformed_record[0..], 0xaa);

    try zduTestSetRawDirStatsXattr(dir_path, malformed_record[0..], allocator);
    try std.testing.expect(Cache.readCachedDirStats(dir_path, allocator) == null);

    var legacy_record: [16]u8 = undefined;
    zduTestEncodeCacheRecord(
        &legacy_record,
        7777,
        now + 60,
    );

    try zduTestSetRawDirSizeXattr(dir_path, legacy_record[0..], allocator);
    const legacy = Cache.readCachedDirStats(dir_path, allocator) orelse return error.SkipZigTest;
    try std.testing.expectEqual(@as(u64, 7777), legacy.size);
    try std.testing.expectEqual(@as(u64, 0), legacy.file_count);
    try std.testing.expectEqual(@as(u64, 0), legacy.dir_count);
}

test "expired dir size cache is recomputed and refreshed" {
    switch (builtin.os.tag) {
        .linux, .macos, .windows => {},
        else => return error.SkipZigTest,
    }

    const allocator = std.testing.allocator;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.createDirPath(std.testing.io, "root/d");

    var bytes = [_]u8{'x'} ** 4096;
    try zduTestWriteFile(&tmp, "root/d/file.dat", bytes[0..]);

    const dir_path = try zduTestTmpPath(allocator, &tmp, "root/d");
    defer allocator.free(dir_path);

    const now = Cache.currentTimestampSeconds() orelse return error.SkipZigTest;

    var expired_record: [16]u8 = undefined;
    zduTestEncodeCacheRecord(
        &expired_record,
        999_999_999,
        if (now == 0) 0 else now - 1,
    );

    try zduTestSetRawDirSizeXattr(dir_path, expired_record[0..], allocator);

    const stats = Scan.computeDirStats(
        dir_path,
        allocator,
        std.testing.io,
        60,
    );

    try std.testing.expect(stats.size > 0);
    try std.testing.expect(stats.size != 999_999_999);

    const refreshed = try zduTestRequireCachedSize(dir_path, allocator);
    try std.testing.expectEqual(stats.size, refreshed);
}

test "refresh cache ignores a still-fresh stats record" {
    switch (builtin.os.tag) {
        .linux, .macos, .windows => {},
        else => return error.SkipZigTest,
    }

    const allocator = std.testing.allocator;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.createDirPath(std.testing.io, "root/d");
    try zduTestWriteFile(&tmp, "root/d/actual.dat", "actual contents");

    const dir_path = try zduTestTmpPath(allocator, &tmp, "root/d");
    defer allocator.free(dir_path);

    const stale: Model.DirStats = .{ .size = 999_999, .file_count = 99, .dir_count = 99 };
    Cache.writeCachedDirStats(dir_path, stale, 1800, allocator);

    const refreshed = Scan.computeDirStatsRefreshing(dir_path, allocator, std.testing.io, 1800);
    try std.testing.expect(refreshed.size != stale.size);
    try std.testing.expectEqual(@as(u64, 1), refreshed.file_count);
    try std.testing.expectEqual(@as(u64, 1), refreshed.dir_count);

    const cached = try zduTestRequireCachedStats(dir_path, allocator);
    try std.testing.expectEqual(refreshed.size, cached.size);
    try std.testing.expectEqual(refreshed.file_count, cached.file_count);
    try std.testing.expectEqual(refreshed.dir_count, cached.dir_count);
}

test "parallel root scan matches serial stack scan" {
    switch (builtin.os.tag) {
        .linux, .macos, .windows => {},
        else => return error.SkipZigTest,
    }

    const allocator = std.testing.allocator;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.createDirPath(std.testing.io, "root/a");
    try tmp.dir.createDirPath(std.testing.io, "root/b");
    try zduTestWriteFile(&tmp, "root/a/one.txt", "1");
    try zduTestWriteFile(&tmp, "root/a/two.txt", "22");
    try zduTestWriteFile(&tmp, "root/b/three.txt", "333");
    try zduTestWriteFile(&tmp, "root/four.txt", "4444");

    const root_path = try zduTestTmpPath(allocator, &tmp, "root");
    defer allocator.free(root_path);

    const serial = try Scan.scanRootStats(std.testing.io, allocator, root_path, .{
        .cache_ttl_seconds = 1800,
        .refresh_cache = true,
        .parallel = false,
        .num_threads = 1,
    });

    const parallel = try Scan.scanRootStats(std.testing.io, allocator, root_path, .{
        .cache_ttl_seconds = 1800,
        .refresh_cache = true,
        .parallel = true,
        .num_threads = 2,
    });

    try std.testing.expectEqual(serial.size, parallel.size);
    try std.testing.expectEqual(serial.file_count, parallel.file_count);
    try std.testing.expectEqual(serial.dir_count, parallel.dir_count);
    try std.testing.expectEqual(@as(u64, 4), parallel.file_count);
    try std.testing.expectEqual(@as(u64, 3), parallel.dir_count);
}

test "dynamic parallel scan splits nested children and waits before parent cache write" {
    switch (builtin.os.tag) {
        .linux, .macos, .windows => {},
        else => return error.SkipZigTest,
    }

    const allocator = std.testing.allocator;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.createDirPath(std.testing.io, "root/huge/a");
    try tmp.dir.createDirPath(std.testing.io, "root/huge/b");
    try zduTestWriteFile(&tmp, "root/huge/a/one.txt", "1");
    try zduTestWriteFile(&tmp, "root/huge/b/two.txt", "22");
    try zduTestWriteFile(&tmp, "root/huge/local.txt", "333");

    const huge_path = try zduTestTmpPath(allocator, &tmp, "root/huge");
    defer allocator.free(huge_path);
    const a_path = try zduTestTmpPath(allocator, &tmp, "root/huge/a");
    defer allocator.free(a_path);
    const b_path = try zduTestTmpPath(allocator, &tmp, "root/huge/b");
    defer allocator.free(b_path);

    Cache.writeCachedDirStats(a_path, .{ .size = 999_999, .file_count = Model.dynamic_split_min_files, .dir_count = 1 }, 1800, allocator);
    Cache.writeCachedDirStats(b_path, .{ .size = 888_888, .file_count = Model.dynamic_split_min_files, .dir_count = 1 }, 1800, allocator);

    const inputs = [_]Scan.DynamicScanInput{
        .{ .path = huge_path, .estimate_files = Model.dynamic_split_min_files * 2 },
    };

    const results = try Scan.computeDynamicScanInputs(std.testing.io, allocator, inputs[0..], .{
        .cache_ttl_seconds = 1800,
        .refresh_cache = true,
        .parallel = true,
        .num_threads = 2,
    }, 2);
    defer allocator.free(results);

    try std.testing.expectEqual(@as(usize, 1), results.len);
    try std.testing.expectEqual(@as(u64, 3), results[0].file_count);
    try std.testing.expectEqual(@as(u64, 3), results[0].dir_count);

    const huge_cached = try zduTestRequireCachedStats(huge_path, allocator);
    try std.testing.expectEqual(results[0].size, huge_cached.size);
    try std.testing.expectEqual(@as(u64, 3), huge_cached.file_count);
    try std.testing.expectEqual(@as(u64, 3), huge_cached.dir_count);

    const a_cached = try zduTestRequireCachedStats(a_path, allocator);
    const b_cached = try zduTestRequireCachedStats(b_path, allocator);
    try std.testing.expectEqual(@as(u64, 1), a_cached.file_count);
    try std.testing.expectEqual(@as(u64, 1), b_cached.file_count);
    try std.testing.expect(a_cached.size != 999_999);
    try std.testing.expect(b_cached.size != 888_888);
}

test "parallel worker count can exceed initial task count for dynamic splitting" {
    try std.testing.expectEqual(@as(usize, 4), Scan.resolvedWorkerCount(true, 4, 1));
    try std.testing.expectEqual(@as(usize, 3), Model.entryScanWorkerCount(true, 3, 1));
    try std.testing.expectEqual(@as(usize, 1), Scan.resolvedWorkerCount(true, 4, 0));
    try std.testing.expectEqual(@as(usize, 1), Model.entryScanWorkerCount(false, 3, 8));
}

test "TUI refresh-cache parallel jobs scan entries" {
    const allocator = std.testing.allocator;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.createDirPath(std.testing.io, "root/a");
    try tmp.dir.createDirPath(std.testing.io, "root/b");
    try zduTestWriteFile(&tmp, "root/a/one.txt", "1");
    try zduTestWriteFile(&tmp, "root/a/two.txt", "22");
    try zduTestWriteFile(&tmp, "root/b/three.txt", "333");

    const root_path = try zduTestTmpPath(allocator, &tmp, "root");
    defer allocator.free(root_path);

    const model = try Model.initLoadingWithOptions(std.testing.io, allocator, root_path, .{
        .cache_ttl_seconds = 1800,
        .refresh_cache = true,
        .parallel = true,
        .num_threads = 2,
    });
    defer model.deinit();

    try std.testing.expect(model.loading == null);
    try std.testing.expect(model.refresh_cache);
    try std.testing.expect(model.parallel);
    try std.testing.expectEqual(@as(usize, 2), model.num_threads);
    try std.testing.expectEqual(Model.EntryRole.summary, model.entries[0].role);
    try std.testing.expectEqual(@as(u64, 3), model.entries[0].file_count);
    try std.testing.expectEqual(@as(u64, 3), model.entries[0].dir_count);

    const a_idx = findEntryIndex(model, "a") orelse return error.SkipZigTest;
    const b_idx = findEntryIndex(model, "b") orelse return error.SkipZigTest;
    try std.testing.expectEqual(@as(u64, 2), model.entries[a_idx].file_count);
    try std.testing.expectEqual(@as(u64, 1), model.entries[a_idx].dir_count);
    try std.testing.expectEqual(@as(u64, 1), model.entries[b_idx].file_count);
    try std.testing.expectEqual(@as(u64, 1), model.entries[b_idx].dir_count);
}

test "TUI scan options propagate when navigating into child directories" {
    const allocator = std.testing.allocator;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.createDirPath(std.testing.io, "root/sub");
    try zduTestWriteFile(&tmp, "root/sub/file.txt", "child");

    const root_path = try zduTestTmpPath(allocator, &tmp, "root");
    defer allocator.free(root_path);

    const model = try Model.initLoadingWithOptions(std.testing.io, allocator, root_path, .{
        .cache_ttl_seconds = 1800,
        .refresh_cache = true,
        .parallel = true,
        .num_threads = 2,
    });
    defer model.deinit();

    model.selected = findEntryIndex(model, "sub") orelse return error.SkipZigTest;
    try model.navigateInto();

    try std.testing.expect(model.parent != null);
    try std.testing.expect(model.loading == null);
    try std.testing.expect(model.refresh_cache);
    try std.testing.expect(model.parallel);
    try std.testing.expectEqual(@as(usize, 2), model.num_threads);
    try std.testing.expectEqual(@as(u64, 1800), model.cache_ttl_seconds);
}

test "TUI refresh-cache serial loading ignores fresh stale child cache" {
    const allocator = std.testing.allocator;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.createDirPath(std.testing.io, "root/d");
    try zduTestWriteFile(&tmp, "root/d/actual.txt", "actual");

    const root_path = try zduTestTmpPath(allocator, &tmp, "root");
    defer allocator.free(root_path);
    const d_path = try zduTestTmpPath(allocator, &tmp, "root/d");
    defer allocator.free(d_path);

    Cache.writeCachedDirStats(d_path, .{ .size = 999_999, .file_count = 99, .dir_count = 99 }, 1800, allocator);

    const model = try Model.initLoadingWithOptions(std.testing.io, allocator, root_path, .{
        .cache_ttl_seconds = 1800,
        .refresh_cache = true,
        .parallel = false,
    });
    defer model.deinit();
    try finishLoading(model, allocator, std.testing.io);

    const d_idx = findEntryIndex(model, "d") orelse return error.SkipZigTest;
    try std.testing.expectEqual(@as(u64, 1), model.entries[d_idx].file_count);
    try std.testing.expectEqual(@as(u64, 1), model.entries[d_idx].dir_count);
    try std.testing.expect(model.entries[d_idx].size != 999_999);
}

test "model does not process /proc" {
    var model = try Model.init(std.testing.io, std.testing.allocator, "/proc");
    defer model.deinit();

    try std.testing.expectEqual(@as(usize, 0), model.entries.len);
    try std.testing.expect(model.loading == null);
}

test "integration: --help prints usage" {
    const allocator = std.testing.allocator;
    const result = try std.process.run(allocator, std.testing.io, .{
        .argv = &.{ "./zig-out/bin/zdu", "--help" },
    });
    defer {
        allocator.free(result.stdout);
        allocator.free(result.stderr);
    }
    try std.testing.expectEqual(std.process.Child.Term{ .exited = 0 }, result.term);
    try std.testing.expect(std.mem.indexOf(u8, result.stdout, "Usage:") != null);
    try std.testing.expect(std.mem.indexOf(u8, result.stdout, "--no-tui") != null);
    try std.testing.expect(std.mem.indexOf(u8, result.stdout, "--version") != null);
}

test "integration: --version prints version" {
    const allocator = std.testing.allocator;
    const result = try std.process.run(allocator, std.testing.io, .{
        .argv = &.{ "./zig-out/bin/zdu", "--version" },
    });
    defer {
        allocator.free(result.stdout);
        allocator.free(result.stderr);
    }
    try std.testing.expectEqual(std.process.Child.Term{ .exited = 0 }, result.term);
    try std.testing.expect(std.mem.indexOf(u8, result.stdout, "zdu") != null);
}

test "integration: --no-tui --summarize prints summary" {
    const allocator = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.createDirPath(std.testing.io, "a/b");
    var f1 = try tmp.dir.createFile(std.testing.io, "a/file1.txt", .{});
    defer f1.close(std.testing.io);
    try f1.writeStreamingAll(std.testing.io, "hello");
    var f2 = try tmp.dir.createFile(std.testing.io, "a/b/file2.txt", .{});
    defer f2.close(std.testing.io);
    try f2.writeStreamingAll(std.testing.io, "world");

    const path = try std.fs.path.join(allocator, &.{
        ".zig-cache",
        "tmp",
        tmp.sub_path[0..],
    });
    defer allocator.free(path);

    const result = try std.process.run(allocator, std.testing.io, .{
        .argv = &.{ "./zig-out/bin/zdu", "--no-tui", "--format", "json", "--summarize", path },
    });
    defer {
        allocator.free(result.stdout);
        allocator.free(result.stderr);
    }
    try std.testing.expectEqual(std.process.Child.Term{ .exited = 0 }, result.term);
    try std.testing.expect(result.stdout.len > 0);
    try std.testing.expect(std.mem.indexOf(u8, result.stdout, "total_size") != null);
    try std.testing.expect(std.mem.indexOf(u8, result.stdout, "total_files") != null);
    try std.testing.expect(std.mem.indexOf(u8, result.stdout, "total_dirs") != null);
}

test "integration: hard links count per path by default and --no-count-links deduplicates" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "first");
    try tmp.dir.createDirPath(io, "second");
    try zduTestWriteFile(&tmp, "first/payload", "hard link payload");
    std.Io.Dir.hardLink(tmp.dir, "first/payload", tmp.dir, "first/alias", io, .{}) catch return error.SkipZigTest;
    std.Io.Dir.hardLink(tmp.dir, "first/payload", tmp.dir, "second/alias", io, .{}) catch return error.SkipZigTest;
    const path = try std.fs.path.join(allocator, &.{ ".zig-cache", "tmp", tmp.sub_path[0..] });
    defer allocator.free(path);
    const expected = Scan.fileSizeOnDiskAt(tmp.dir, "first/payload", io);

    const counted = try std.process.run(allocator, io, .{
        .argv = &.{ "./zig-out/bin/zdu", "--no-tui", "--format", "json", path },
    });
    defer {
        allocator.free(counted.stdout);
        allocator.free(counted.stderr);
    }
    const deduplicated = try std.process.run(allocator, io, .{
        .argv = &.{ "./zig-out/bin/zdu", "--no-tui", "--format", "json", "--no-count-links", path },
    });
    defer {
        allocator.free(deduplicated.stdout);
        allocator.free(deduplicated.stderr);
    }
    try std.testing.expectEqual(std.process.Child.Term{ .exited = 0 }, counted.term);
    try std.testing.expectEqual(std.process.Child.Term{ .exited = 0 }, deduplicated.term);
    const counted_needle = try std.fmt.allocPrint(allocator, "\"total_size\": {}", .{expected * 3});
    defer allocator.free(counted_needle);
    const deduplicated_needle = try std.fmt.allocPrint(allocator, "\"total_size\": {}", .{expected});
    defer allocator.free(deduplicated_needle);
    try std.testing.expect(std.mem.indexOf(u8, counted.stdout, counted_needle) != null);
    try std.testing.expect(std.mem.indexOf(u8, deduplicated.stdout, deduplicated_needle) != null);
}

test "Escape cancels delete confirmation" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try zduTestWriteFile(&tmp, "victim.txt", "delete me");

    const root_path = try std.fs.path.join(std.testing.allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    defer std.testing.allocator.free(root_path);

    const model = try Model.init(std.testing.io, std.testing.allocator, root_path);
    defer model.deinit();

    model.selected = findEntryIndex(model, "victim.txt") orelse return error.SkipZigTest;
    try model.deleteSelected();
    try std.testing.expect(model.confirm_delete != null);

    var ctx = testEventContext(std.testing.allocator, std.testing.io);
    defer ctx.cmds.deinit(std.testing.allocator);

    try model.handleEvent(&ctx, .{ .key_press = .{ .codepoint = vaxis.Key.escape } });

    try std.testing.expect(model.confirm_delete == null);
    try std.testing.expect(ctx.redraw);

    // File should still exist
    const victim_check_path = try std.fs.path.join(std.testing.allocator, &.{ root_path, "victim.txt" });
    defer std.testing.allocator.free(victim_check_path);
    _ = try std.Io.Dir.cwd().statFile(std.testing.io, victim_check_path, .{});
}

test "right-click on directory opens delete confirmation" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    try tmp.dir.createDirPath(io, "subdir");
    const root = try std.fs.path.join(allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    defer allocator.free(root);
    const model = try Model.init(io, allocator, root);
    defer model.deinit();
    model.last_visible_rows = 2;
    var ctx = testEventContext(allocator, io);
    defer ctx.cmds.deinit(allocator);
    try model.handleEvent(&ctx, .{ .mouse = .{
        .type = .press,
        .button = .right,
        .row = 3,
        .col = 0,
        .mods = .{},
    } });
    try std.testing.expectEqualStrings("subdir", model.confirm_delete.?.name);
    try std.testing.expect(ctx.redraw);
}

// ============================================
// Synthetic File System Helpers
// ============================================

const SyntheticConfig = struct {
    l1_count: usize,
    l2_count: usize,
    files_per_l2: usize,
    file_size: usize,
};

fn syntheticFsCreate(tmp: *std.testing.TmpDir, config: SyntheticConfig) !void {
    const content = try std.testing.allocator.alloc(u8, config.file_size);
    defer std.testing.allocator.free(content);
    @memset(content, 'x');

    var l1_buf: [16]u8 = undefined;
    var l2_buf: [32]u8 = undefined;
    var file_buf: [48]u8 = undefined;

    for (0..config.l1_count) |l1| {
        const l1_name = std.fmt.bufPrint(&l1_buf, "d{d:0>2}", .{l1}) catch continue;
        try tmp.dir.createDirPath(std.testing.io, l1_name);

        for (0..config.l2_count) |l2| {
            const l2_path = std.fmt.bufPrint(&l2_buf, "{s}/s{d:0>2}", .{ l1_name, l2 }) catch continue;
            try tmp.dir.createDirPath(std.testing.io, l2_path);

            for (0..config.files_per_l2) |f| {
                const file_path = std.fmt.bufPrint(&file_buf, "{s}/f{d:0>4}", .{ l2_path, f }) catch continue;
                var file = try tmp.dir.createFile(std.testing.io, file_path, .{});
                defer file.close(std.testing.io);
                try file.writeStreamingAll(std.testing.io, content);
            }
        }
    }
}

fn syntheticFsRootPath(tmp: *std.testing.TmpDir, allocator: mem.Allocator) ![]u8 {
    return std.fs.path.join(allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path });
}

fn zduTestReadSurfaceRow(allocator: mem.Allocator, surface: vxfw.Surface, row: u16) ![]u8 {
    if (row >= surface.size.height) return allocator.dupe(u8, "");
    var chars: std.ArrayList(u8) = .empty;
    defer chars.deinit(allocator);
    for (0..surface.size.width) |col| {
        const cell = surface.readCell(@intCast(col), row);
        try chars.appendSlice(allocator, cell.char.grapheme);
    }
    // Trim trailing spaces
    var end = chars.items.len;
    while (end > 0 and chars.items[end - 1] == ' ') end -= 1;
    return allocator.dupe(u8, chars.items[0..end]);
}

// ============================================
// Synthetic File System Tests
// ============================================

test "synthetic 100K file system scan consistency" {
    if (!@import("build_options").full_tests) {
        return error.SkipZigTest;
    }

    switch (builtin.os.tag) {
        .linux, .macos, .windows => {},
        else => return error.SkipZigTest,
    }

    const allocator = std.testing.allocator;
    const io = std.testing.io;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    // Create: 10 l1 dirs * 10 l2 dirs * 1000 files = 100,000 files
    const config = SyntheticConfig{
        .l1_count = 10,
        .l2_count = 10,
        .files_per_l2 = 1000,
        .file_size = 1024,
    };
    try syntheticFsCreate(&tmp, config);

    const root_path = try syntheticFsRootPath(&tmp, allocator);
    defer allocator.free(root_path);

    // Ground truth: serial stack scan with no cache
    const ground_truth = try Scan.computeDirStatsStackRefreshing(root_path, allocator, io, 0);

    const expected_files = config.l1_count * config.l2_count * config.files_per_l2;
    const expected_dirs = 1 + config.l1_count + (config.l1_count * config.l2_count);

    try std.testing.expectEqual(expected_files, ground_truth.file_count);
    try std.testing.expectEqual(expected_dirs, ground_truth.dir_count);
    try std.testing.expect(ground_truth.size > 0);

    // Parallel scan should match ground truth
    const parallel = try Scan.scanRootStats(io, allocator, root_path, .{
        .cache_ttl_seconds = 0,
        .refresh_cache = true,
        .parallel = true,
        .num_threads = 4,
    });

    try std.testing.expectEqual(ground_truth.size, parallel.size);
    try std.testing.expectEqual(ground_truth.file_count, parallel.file_count);
    try std.testing.expectEqual(ground_truth.dir_count, parallel.dir_count);

    // TUI model (parallel path) should match ground truth
    const model = try Model.initLoadingWithOptions(io, allocator, root_path, .{
        .cache_ttl_seconds = 0,
        .refresh_cache = true,
        .parallel = true,
        .num_threads = 4,
    });
    defer model.deinit();

    try finishLoading(model, allocator, io);

    const summary = model.entries[0];
    try std.testing.expectEqual(Model.EntryRole.summary, summary.role);
    try std.testing.expectEqual(ground_truth.size, summary.size);
    try std.testing.expectEqual(ground_truth.file_count, summary.file_count);
    try std.testing.expectEqual(ground_truth.dir_count, summary.dir_count);

    // Verify root has expected number of item entries (the l1 dirs)
    var root_item_count: usize = 0;
    for (model.entries) |entry| {
        if (entry.role == .item) root_item_count += 1;
    }
    try std.testing.expectEqual(config.l1_count, root_item_count);

    // Navigate into first l1 dir
    const first_l1_idx = findEntryIndex(model, "d00") orelse return error.SkipZigTest;
    model.selected = first_l1_idx;
    try model.navigateInto();
    try finishLoading(model, allocator, io);

    try std.testing.expect(std.mem.indexOf(u8, model.cwd, "d00") != null);
    try std.testing.expect(model.parent != null);

    // d00 should have l2_count dirs as items
    var d00_item_count: usize = 0;
    for (model.entries) |entry| {
        if (entry.role == .item) d00_item_count += 1;
    }
    try std.testing.expectEqual(config.l2_count, d00_item_count);

    // In child directories, entries[0] is the parent ".." entry (no summary)
    const d00_parent = model.entries[0];
    try std.testing.expectEqual(Model.EntryRole.parent, d00_parent.role);
    try std.testing.expectEqualStrings("..", d00_parent.name);

    // The ".." entry should show the parent (root) total size
    const root_summary = model.parent.?.entries[0];
    try std.testing.expectEqual(root_summary.size, d00_parent.size);
    try std.testing.expectEqual(root_summary.file_count, d00_parent.file_count);
    try std.testing.expectEqual(root_summary.dir_count, d00_parent.dir_count);

    // Verify the d00 entry in the root had the correct stats
    const d00_in_root = model.parent.?.entries[findEntryIndex(model.parent.?, "d00") orelse return error.SkipZigTest];
    try std.testing.expectEqual(@as(u64, config.l2_count * config.files_per_l2), d00_in_root.file_count);
    try std.testing.expectEqual(@as(u64, config.l2_count + 1), d00_in_root.dir_count);

    // Navigate into first l2 dir
    const first_l2_idx = findEntryIndex(model, "s00") orelse return error.SkipZigTest;
    model.selected = first_l2_idx;
    try model.navigateInto();
    try finishLoading(model, allocator, io);

    // s00 should have files_per_l2 files
    var s00_file_count: usize = 0;
    for (model.entries) |entry| {
        if (entry.role == .item and !entry.is_dir) s00_file_count += 1;
    }
    try std.testing.expectEqual(config.files_per_l2, s00_file_count);

    // Spot-check: every file in s00 should have the same size
    const expected_file_size = if (model.entries.len > 1) model.entries[1].size else 0;
    for (model.entries) |entry| {
        if (entry.role == .item and !entry.is_dir) {
            try std.testing.expectEqual(expected_file_size, entry.size);
        }
    }

    // Navigate up to d00
    try model.navigateUp();
    try std.testing.expect(std.mem.indexOf(u8, model.cwd, "d00") != null);

    // Navigate up to root
    try model.navigateUp();
    try std.testing.expectEqualStrings(root_path, model.cwd);
    try std.testing.expect(model.parent == null);

    // Root summary should still match ground truth after navigation
    try std.testing.expectEqual(ground_truth.size, model.entries[0].size);
    try std.testing.expectEqual(ground_truth.file_count, model.entries[0].file_count);
}

test "synthetic file system draw displays correct sizes" {
    if (!@import("build_options").full_tests) {
        return error.SkipZigTest;
    }

    const allocator = std.testing.allocator;
    const io = std.testing.io;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    // Small tree for draw testing: 2 * 2 * 3 = 12 files
    const config = SyntheticConfig{
        .l1_count = 2,
        .l2_count = 2,
        .files_per_l2 = 3,
        .file_size = 1024,
    };
    try syntheticFsCreate(&tmp, config);

    const root_path = try syntheticFsRootPath(&tmp, allocator);
    defer allocator.free(root_path);

    const model = try Model.initLoadingWithOptions(io, allocator, root_path, .{
        .cache_ttl_seconds = 0,
        .refresh_cache = true,
    });
    defer model.deinit();
    try finishLoading(model, allocator, io);

    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();

    const draw_ctx = vxfw.DrawContext{
        .arena = arena.allocator(),
        .min = .{ .width = 80, .height = 24 },
        .max = .{ .width = 80, .height = 24 },
        .cell_size = .{ .width = 8, .height = 16 },
    };

    const surface = try model.draw(draw_ctx);

    // Read row 2 (first entry line after title)
    const row2_text = try zduTestReadSurfaceRow(allocator, surface, 2);
    defer allocator.free(row2_text);

    // Should contain the root summary with [ROOT] and size
    try std.testing.expect(std.mem.indexOf(u8, row2_text, "[ROOT]") != null);

    var size_buf: [32]u8 = undefined;
    const root_size_str = Model.formatSize(&size_buf, model.entries[0].size);
    try std.testing.expect(std.mem.indexOf(u8, row2_text, root_size_str) != null);

    // Should show file count
    var file_count_buf: [32]u8 = undefined;
    const file_count_str = try std.fmt.bufPrint(&file_count_buf, "{d}", .{model.entries[0].file_count});
    try std.testing.expect(std.mem.indexOf(u8, row2_text, file_count_str) != null);

    // Navigate into d00 and redraw
    model.selected = findEntryIndex(model, "d00") orelse return error.SkipZigTest;
    try model.navigateInto();
    try finishLoading(model, allocator, io);

    {
        var arena2 = std.heap.ArenaAllocator.init(allocator);
        defer arena2.deinit();

        const draw_ctx2 = vxfw.DrawContext{
            .arena = arena2.allocator(),
            .min = .{ .width = 80, .height = 24 },
            .max = .{ .width = 80, .height = 24 },
            .cell_size = .{ .width = 8, .height = 16 },
        };

        const surface2 = try model.draw(draw_ctx2);

        const d00_row2 = try zduTestReadSurfaceRow(allocator, surface2, 2);
        defer allocator.free(d00_row2);

        // Should show parent ".." entry with [DIR]
        try std.testing.expect(std.mem.indexOf(u8, d00_row2, "..") != null);
        try std.testing.expect(std.mem.indexOf(u8, d00_row2, "[DIR]") != null);

        var d00_size_buf: [32]u8 = undefined;
        const d00_size_str = Model.formatSize(&d00_size_buf, model.entries[0].size);
        try std.testing.expect(std.mem.indexOf(u8, d00_row2, d00_size_str) != null);
    }

    // Navigate into s00 and redraw
    model.selected = findEntryIndex(model, "s00") orelse return error.SkipZigTest;
    try model.navigateInto();
    try finishLoading(model, allocator, io);

    {
        var arena3 = std.heap.ArenaAllocator.init(allocator);
        defer arena3.deinit();

        const draw_ctx3 = vxfw.DrawContext{
            .arena = arena3.allocator(),
            .min = .{ .width = 80, .height = 24 },
            .max = .{ .width = 80, .height = 24 },
            .cell_size = .{ .width = 8, .height = 16 },
        };

        const surface3 = try model.draw(draw_ctx3);

        const s00_row2 = try zduTestReadSurfaceRow(allocator, surface3, 2);
        defer allocator.free(s00_row2);

        // s00 should show [DIR] parent entry
        try std.testing.expect(std.mem.indexOf(u8, s00_row2, "..") != null);
        try std.testing.expect(std.mem.indexOf(u8, s00_row2, "[DIR]") != null);

        // Verify one of the file rows shows [FILE] and size
        const s00_row3 = try zduTestReadSurfaceRow(allocator, surface3, 3);
        defer allocator.free(s00_row3);
        try std.testing.expect(std.mem.indexOf(u8, s00_row3, "[FILE]") != null);
    }
}

test "synthetic fs delete updates parent sizes recursively" {
    if (!@import("build_options").full_tests) {
        return error.SkipZigTest;
    }

    switch (builtin.os.tag) {
        .linux, .macos, .windows => {},
        else => return error.SkipZigTest,
    }

    const allocator = std.testing.allocator;
    const io = std.testing.io;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    // Small tree: 2 l1 dirs * 2 l2 dirs * 3 files = 12 files
    const config = SyntheticConfig{
        .l1_count = 2,
        .l2_count = 2,
        .files_per_l2 = 3,
        .file_size = 1024,
    };
    try syntheticFsCreate(&tmp, config);

    const root_path = try syntheticFsRootPath(&tmp, allocator);
    defer allocator.free(root_path);

    const d00_path = try std.fs.path.join(allocator, &.{ root_path, "d00" });
    defer allocator.free(d00_path);

    // Load with cache so delete propagation writes cache
    const model = try Model.initLoadingWithOptions(io, allocator, root_path, .{
        .cache_ttl_seconds = 3600,
        .refresh_cache = true,
    });
    defer model.deinit();
    try finishLoading(model, allocator, io);

    // Record initial root stats
    const initial_root_size = model.entries[0].size;
    const initial_root_files = model.entries[0].file_count;

    // Navigate into d00 -> s00
    model.selected = findEntryIndex(model, "d00") orelse return error.SkipZigTest;
    try model.navigateInto();
    try finishLoading(model, allocator, io);

    model.selected = findEntryIndex(model, "s00") orelse return error.SkipZigTest;
    try model.navigateInto();
    try finishLoading(model, allocator, io);

    // Find a file and record its size
    const file_idx = findEntryIndex(model, "f000") orelse return error.SkipZigTest;
    const file_size = model.entries[file_idx].size;

    // Delete the file
    model.selected = file_idx;
    try model.deleteSelected();
    try model.confirmDelete();
    try finishLoading(model, allocator, io);

    // File should be gone from current entries
    try std.testing.expect(findEntryIndex(model, "f000") == null);

    // The ".." entry should show updated parent (d00) stats
    const d00_parent_after_file_delete = model.entries[0];
    try std.testing.expectEqual(Model.EntryRole.parent, d00_parent_after_file_delete.role);

    // Navigate up to d00
    try model.navigateUp();
    try finishLoading(model, allocator, io);

    // Navigate up to root
    try model.navigateUp();
    try finishLoading(model, allocator, io);

    // Root should have one less file and reduced size
    try std.testing.expectEqual(initial_root_files - 1, model.entries[0].file_count);
    try std.testing.expectEqual(initial_root_size - file_size, model.entries[0].size);

    // Verify cache was updated for root
    const root_cached = try zduTestRequireCachedStats(root_path, allocator);
    try std.testing.expectEqual(model.entries[0].size, root_cached.size);
    try std.testing.expectEqual(model.entries[0].file_count, root_cached.file_count);

    // Verify cache was updated for d00
    const d00_cached = try zduTestRequireCachedStats(d00_path, allocator);
    try std.testing.expectEqual(model.entries[findEntryIndex(model, "d00") orelse return error.SkipZigTest].size, d00_cached.size);
    try std.testing.expectEqual(@as(u64, 5), d00_cached.file_count); // 2 l2 dirs * 3 files - 1 deleted = 5

    // Now delete a directory (s01 from d00)
    model.selected = findEntryIndex(model, "d00") orelse return error.SkipZigTest;
    try model.navigateInto();
    try finishLoading(model, allocator, io);

    const s01_idx = findEntryIndex(model, "s01") orelse return error.SkipZigTest;
    const s01_size = model.entries[s01_idx].size;
    const s01_files = model.entries[s01_idx].file_count;

    model.selected = s01_idx;
    try model.deleteSelected();
    try model.confirmDelete();
    try finishLoading(model, allocator, io);

    // s01 should be gone from d00 entries
    try std.testing.expect(findEntryIndex(model, "s01") == null);

    // Navigate up to root
    try model.navigateUp();
    try finishLoading(model, allocator, io);

    // Root should reflect both deletions
    try std.testing.expectEqual(initial_root_files - 1 - s01_files, model.entries[0].file_count);
    try std.testing.expectEqual(initial_root_size - file_size - s01_size, model.entries[0].size);

    // Verify the d00 entry in root reflects the dir deletion
    const d00_after_dir_delete = model.entries[findEntryIndex(model, "d00") orelse return error.SkipZigTest];
    try std.testing.expectEqual(@as(u64, 2), d00_after_dir_delete.file_count); // only s00 remains with 2 files
    try std.testing.expectEqual(@as(u64, 2), d00_after_dir_delete.dir_count); // s00 + self

    // Verify updated root cache
    const root_cached_final = try zduTestRequireCachedStats(root_path, allocator);
    try std.testing.expectEqual(model.entries[0].size, root_cached_final.size);
    try std.testing.expectEqual(model.entries[0].file_count, root_cached_final.file_count);
}
