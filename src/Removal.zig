const builtin = @import("builtin");
const std = @import("std");
const Cache = @import("Cache.zig");
const Dir = std.Io.Dir;
const Stat = std.Io.File.Stat;

const darwin = struct {
    extern "c" fn acl_get_link_np([*:0]const u8, u32) ?*anyopaque;
    extern "c" fn acl_get_entry(*anyopaque, c_int, *?*anyopaque) c_int;
    extern "c" fn acl_get_tag_type(*anyopaque, *u32) c_int;
    extern "c" fn acl_get_permset(*anyopaque, *?*anyopaque) c_int;
    extern "c" fn acl_get_perm_np(*anyopaque, u32) c_int;
    extern "c" fn acl_free(*anyopaque) c_int;
};

const windows = struct {
    const Handle = std.os.windows.HANDLE;
    extern "kernel32" fn CreateFileW([*:0]const u16, u32, u32, ?*anyopaque, u32, u32, ?Handle) Handle;
    extern "kernel32" fn CloseHandle(Handle) c_int;
    extern "kernel32" fn GetFileInformationByHandleEx(Handle, c_int, *anyopaque, u32) c_int;
    const FileId = extern struct { volume: u64, id: [16]u8 };
};

pub const Progress = struct {
    checked: std.atomic.Value(usize) = .init(0),
    removed: std.atomic.Value(usize) = .init(0),
    cancelled: std.atomic.Value(bool) = .init(false),
    phase: std.atomic.Value(Phase) = .init(.checking),
    pub const Phase = enum(u8) { checking, removing, invalidating };

    fn check(progress: *Progress) !void {
        if (progress.cancelled.load(.monotonic)) return error.DeletionCancelled;
    }
};

const Node = struct {
    name: []const u8,
    expected: Stat,
    children: []const Node = &.{},
};

pub fn sameObject(before: Stat, after: Stat) bool {
    return before.inode == after.inode and before.kind == after.kind;
}

pub fn sameEntry(before: Stat, after: Stat) bool {
    return sameObject(before, after) and before.ctime.nanoseconds == after.ctime.nanoseconds and
        before.mtime.nanoseconds == after.mtime.nanoseconds and before.size == after.size;
}

fn fileStat(dir: Dir, io: std.Io, name: []const u8) !Stat {
    return dir.statFile(io, name, .{ .follow_symlinks = false });
}

fn macRemovalStat(parent: Dir, name: [:0]const u8) !std.c.Stat {
    var data: std.c.Stat = undefined;
    if (std.c.fstatat(parent.handle, name, &data, std.c.AT.SYMLINK_NOFOLLOW) != 0)
        return error.CannotCheckDeletion;
    return data;
}

fn macAcl(path: [:0]const u8, permission: u32) !void {
    const acl = darwin.acl_get_link_np(path, 0x100) orelse {
        return switch (std.c.errno(@as(c_int, -1))) {
            .NOENT, .NOATTR, .OPNOTSUPP => {},
            else => error.CannotCheckDeleteAcl,
        };
    };
    defer _ = darwin.acl_free(acl);
    var next: c_int = 0; // ACL_FIRST_ENTRY
    while (true) {
        var entry: ?*anyopaque = null;
        if (darwin.acl_get_entry(acl, next, &entry) != 0) return;
        next = -1; // ACL_NEXT_ENTRY
        var tag: u32 = 0;
        if (darwin.acl_get_tag_type(entry.?, &tag) != 0) return error.CannotCheckDeleteAcl;
        if (tag != 2) continue; // ACL_EXTENDED_DENY
        var permissions: ?*anyopaque = null;
        if (darwin.acl_get_permset(entry.?, &permissions) != 0) return error.CannotCheckDeleteAcl;
        if (darwin.acl_get_perm_np(permissions.?, permission) != 0) return error.DeleteAclDenied;
    }
}

fn checkPlatform(allocator: std.mem.Allocator, parent: Dir, name: [:0]const u8, path: [:0]const u8, stat: Stat, parent_check: bool) !u64 {
    switch (builtin.os.tag) {
        .linux => {
            const linux = std.os.linux;
            var data: linux.Statx = undefined;
            const flags = linux.AT.SYMLINK_NOFOLLOW;
            const fields: linux.STATX = .{ .MNT_ID = true, .UID = true, .MODE = true };
            if (linux.errno(linux.statx(parent.handle, name, flags, fields, &data)) != .SUCCESS or
                !data.mask.MNT_ID or !data.mask.UID or !data.mask.MODE) return error.CannotCheckDeletion;
            if (data.attributes.IMMUTABLE or data.attributes.APPEND) return error.RemovalProtected;
            const uid = linux.geteuid();
            if (uid != 0 and !parent_check) {
                var owner: linux.Statx = undefined;
                if (linux.errno(linux.statx(parent.handle, ".", flags, fields, &owner)) != .SUCCESS or
                    !owner.mask.UID or !owner.mask.MODE) return error.CannotCheckDeletion;
                if (owner.mode & 0o1000 != 0 and owner.uid != uid and data.uid != uid) return error.StickyDirectory;
            }
            return data.mnt_id;
        },
        .macos => {
            const data = try macRemovalStat(parent, name);
            if (data.flags & 0x00060006 != 0) return error.RemovalProtected;
            const uid = std.c.geteuid();
            if (!parent_check and uid != 0 and data.uid != uid) {
                const owner = try macRemovalStat(parent, ".");
                if (owner.mode & 0o1000 != 0 and owner.uid != uid) return error.StickyDirectory;
            }
            try macAcl(path, if (parent_check) 1 << 6 else 1 << 4);
            return @as(u32, @bitCast(data.dev));
        },
        .windows => {
            if (stat.kind != .directory and (@intFromEnum(stat.permissions) & 1) != 0) return error.RemovalProtected;
            const name_w = try std.unicode.wtf8ToWtf16LeAllocZ(allocator, path);
            defer allocator.free(name_w);
            const desired_access: u32 = if (parent_check) 0x80 else 0x10000; // READ_ATTRIBUTES or DELETE
            const handle = windows.CreateFileW(name_w, desired_access, 7, null, 3, 0x02200000, null);
            if (@intFromPtr(handle) == std.math.maxInt(usize)) return error.DeleteAccessDenied;
            defer _ = windows.CloseHandle(handle);
            var identity: windows.FileId = undefined;
            if (windows.GetFileInformationByHandleEx(handle, 18, &identity, @sizeOf(windows.FileId)) == 0)
                return error.CannotCheckDeletion;
            return identity.volume;
        },
        else => return error.UnsupportedPlatform,
    }
}

fn inspect(
    allocator: std.mem.Allocator,
    io: std.Io,
    parent: Dir,
    name: [:0]const u8,
    path: [:0]const u8,
    expected: Stat,
    volume: u64,
    progress: *Progress,
) anyerror!Node {
    try progress.check();
    const current = try fileStat(parent, io, name);
    if (!sameEntry(expected, current)) return error.TargetChanged;
    if (try checkPlatform(allocator, parent, name, path, current, false) != volume) return error.MountBoundary;
    _ = progress.checked.fetchAdd(1, .monotonic);
    var node: Node = .{ .name = name, .expected = current };
    if (current.kind != .directory) return node;
    const dir = try parent.openDir(io, name, .{ .iterate = true, .follow_symlinks = false });
    defer dir.close(io);
    if (!sameEntry(current, try dir.stat(io))) return error.TargetChanged;
    try dir.access(io, ".", .{ .write = true, .execute = true });
    if (try checkPlatform(allocator, dir, ".", path, current, true) != volume) return error.MountBoundary;
    var children: std.ArrayList(Node) = .empty;
    var iter = dir.iterate();
    while (try iter.next(io)) |entry| {
        const child_name = try allocator.dupeZ(u8, entry.name);
        const child_path = try std.fs.path.joinZ(std.heap.page_allocator, &.{ path, child_name });
        defer std.heap.page_allocator.free(child_path);
        const child = try fileStat(dir, io, child_name);
        try children.append(allocator, try inspect(allocator, io, dir, child_name, child_path, child, volume, progress));
    }
    if (!sameEntry(current, try dir.stat(io))) return error.TargetChanged;
    node.children = children.items;
    return node;
}

fn removeNode(io: std.Io, parent: Dir, node: Node, progress: *Progress) anyerror!void {
    try progress.check();
    if (!sameEntry(node.expected, try fileStat(parent, io, node.name))) return error.TargetChanged;
    if (node.expected.kind == .directory) {
        {
            const dir = try parent.openDir(io, node.name, .{ .iterate = true, .follow_symlinks = false });
            defer dir.close(io);
            if (!sameEntry(node.expected, try dir.stat(io))) return error.TargetChanged;
            for (node.children) |child| try removeNode(io, dir, child, progress);
        }
        try progress.check();
        if (!sameObject(node.expected, try fileStat(parent, io, node.name))) return error.TargetChanged;
        try parent.deleteDir(io, node.name);
    } else {
        try parent.deleteFile(io, node.name);
    }
    _ = progress.removed.fetchAdd(1, .monotonic);
}

pub fn run(io: std.Io, parent: Dir, parent_path: []const u8, name: []const u8, expected: Stat, progress: *Progress) !void {
    if (name.len == 0 or std.fs.path.basename(name).len != name.len or
        std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, ".."))
        return error.InvalidEntryName;
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const name_z = try allocator.dupeZ(u8, name);
    const parent_path_z = try allocator.dupeZ(u8, parent_path);
    const path = try std.fs.path.joinZ(allocator, &.{ parent_path, name });
    const parent_stat = try parent.stat(io);
    try parent.access(io, ".", .{ .write = true, .execute = true });
    const volume = try checkPlatform(allocator, parent, ".", parent_path_z, parent_stat, true);
    const plan = try inspect(allocator, io, parent, name_z, path, expected, volume, progress);
    progress.phase.store(.removing, .monotonic);
    try removeNode(io, parent, plan, progress);
}

pub fn invalidateAncestors(io: std.Io, parent: Dir) !bool {
    var dir = try parent.openDir(io, ".", .{ .iterate = true });
    defer dir.close(io);
    var complete = true;
    while (true) {
        const identity = try dir.stat(io);
        if (!Cache.invalidate(dir, io) and Cache.readCachedDirStatsFd(dir) != null) complete = false;
        const next = try dir.openDir(io, "..", .{ .iterate = true });
        errdefer next.close(io);
        if (sameObject(identity, try next.stat(io))) {
            next.close(io);
            return complete;
        }
        dir.close(io);
        dir = next;
    }
}

test "macOS removal reads inode, owner and sticky mode with the native stat ABI" {
    if (builtin.os.tag != .macos) return error.SkipZigTest;

    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.setPermissions(io, .fromMode(0o1700));
    const file = try tmp.dir.createFile(io, "owned-file", .{ .permissions = .fromMode(0o600) });
    file.close(io);

    const parent = try macRemovalStat(tmp.dir, ".");
    const target = try macRemovalStat(tmp.dir, "owned-file");
    try std.testing.expectEqual(std.c.geteuid(), parent.uid);
    try std.testing.expectEqual(std.c.geteuid(), target.uid);
    try std.testing.expectEqual(@as(u16, 0o1700), parent.mode & 0o7777);
    try std.testing.expectEqual(@as(u16, 0o600), target.mode & 0o7777);
    try std.testing.expectEqual(parent.dev, target.dev);
    try std.testing.expectEqual((try fileStat(tmp.dir, io, "owned-file")).inode, target.ino);
}
