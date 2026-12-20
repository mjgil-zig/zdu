const std = @import("std");
const mem = std.mem;

const builtin = @import("builtin");

pub const have_posix_stat = builtin.link_libc and (builtin.os.tag == .linux or builtin.os.tag == .macos);

pub const FileKey = struct {
    device: u64,
    inode: u64,
};

pub const FileIdentity = struct {
    key: ?FileKey = null,
    links: u64 = 1,
};

pub const FileInfo = struct {
    size: u64 = 0,
    identity: FileIdentity = .{},
};

pub const FileTracker = struct {
    seen: std.AutoHashMap(FileKey, void),
    deduplicate: bool = true,

    pub fn init(allocator: std.mem.Allocator, deduplicate: bool) FileTracker {
        return .{ .seen = std.AutoHashMap(FileKey, void).init(allocator), .deduplicate = deduplicate };
    }

    pub fn deinit(tracker: *FileTracker) void {
        tracker.seen.deinit();
    }

    pub fn isDuplicate(tracker: *FileTracker, identity: FileIdentity) !bool {
        if (!tracker.deduplicate or identity.links <= 1) return false;
        const key = identity.key orelse return false;
        const result = try tracker.seen.getOrPut(key);
        return result.found_existing;
    }
};
pub const PosixStat = if (have_posix_stat) std.c.Stat else struct {
    size: i64 = 0,
    mode: u32 = 0,
    blocks: i64 = 0,
};

pub const c_stat = if (have_posix_stat) struct {
    extern "c" fn fstatat(dirfd: std.c.fd_t, path: [*:0]const u8, buf: *std.c.Stat, flag: u32) c_int;
} else struct {};

pub fn posixStatIsRegular(stat: PosixStat) bool {
    if (comptime !have_posix_stat) return false;
    return std.c.S.ISREG(stat.mode);
}

pub fn posixStatIsDirectory(stat: PosixStat) bool {
    if (comptime !have_posix_stat) return false;
    return std.c.S.ISDIR(stat.mode);
}

pub fn posixStatApparentSize(stat: PosixStat) u64 {
    return if (stat.size < 0) 0 else @intCast(stat.size);
}

pub fn posixStatAllocatedSize(stat: PosixStat) u64 {
    const apparent_size = posixStatApparentSize(stat);
    if (!posixStatIsRegular(stat)) return apparent_size;
    if (stat.blocks <= 0) return apparent_size;
    return @as(u64, @intCast(stat.blocks)) * 512;
}

pub fn posixStatIdentity(stat: PosixStat) FileIdentity {
    if (comptime !have_posix_stat) return .{};
    return .{
        .key = .{
            .device = @intCast(stat.dev),
            .inode = @intCast(stat.ino),
        },
        .links = @intCast(stat.nlink),
    };
}

pub fn fileStatIdentity(stat: std.Io.File.Stat) FileIdentity {
    const links: u64 = @intCast(stat.nlink);
    if (stat.inode == 0) return .{ .links = links };
    return .{
        .key = .{ .device = 0, .inode = @intCast(stat.inode) },
        .links = links,
    };
}

pub fn cStatAt(dir: std.Io.Dir, sub_path: []const u8) ?PosixStat {
    if (comptime !have_posix_stat) return null;

    var path_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    if (sub_path.len + 1 > path_buf.len) return null;
    @memcpy(path_buf[0..sub_path.len], sub_path);
    path_buf[sub_path.len] = 0;
    var stat: PosixStat = undefined;
    if (c_stat.fstatat(dir.handle, @ptrCast(path_buf[0..sub_path.len :0].ptr), &stat, std.c.AT.SYMLINK_NOFOLLOW) != 0) {
        return null;
    }
    return stat;
}

pub fn fileInfoOnDiskAt(dir: std.Io.Dir, sub_path: []const u8, io: std.Io) FileInfo {
    return switch (builtin.os.tag) {
        .linux => if (builtin.link_libc) fileInfoOnDiskWithLibcAt(dir, sub_path, io) else fileInfoOnDiskFallbackAt(dir, sub_path, io),
        .macos => if (builtin.cpu.arch == .x86_64)
            fileInfoOnDiskFallbackAt(dir, sub_path, io)
        else if (builtin.link_libc)
            fileInfoOnDiskWithLibcAt(dir, sub_path, io)
        else
            fileInfoOnDiskFallbackAt(dir, sub_path, io),
        else => fileInfoOnDiskFallbackAt(dir, sub_path, io),
    };
}

pub fn fileInfoOnDiskWithLibcAt(dir: std.Io.Dir, sub_path: []const u8, io: std.Io) FileInfo {
    if (comptime !have_posix_stat) return fileInfoOnDiskFallbackAt(dir, sub_path, io);

    const stat = cStatAt(dir, sub_path) orelse return fileInfoOnDiskFallbackAt(dir, sub_path, io);
    return .{ .size = posixStatAllocatedSize(stat), .identity = posixStatIdentity(stat) };
}

pub fn fileInfoOnDiskFallbackAt(dir: std.Io.Dir, sub_path: []const u8, io: std.Io) FileInfo {
    const stat = dir.statFile(io, sub_path, .{ .follow_symlinks = false }) catch return .{};
    return .{ .size = stat.size, .identity = fileStatIdentity(stat) };
}

pub fn fileSizeOnDiskAt(dir: std.Io.Dir, sub_path: []const u8, io: std.Io) u64 {
    return fileInfoOnDiskAt(dir, sub_path, io).size;
}

pub fn fileSizeOnDiskWithLibcAt(dir: std.Io.Dir, sub_path: []const u8, io: std.Io) u64 {
    return fileInfoOnDiskWithLibcAt(dir, sub_path, io).size;
}

pub fn fileSizeOnDiskFallbackAt(dir: std.Io.Dir, sub_path: []const u8, io: std.Io) u64 {
    return fileInfoOnDiskFallbackAt(dir, sub_path, io).size;
}
