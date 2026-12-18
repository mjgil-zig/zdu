const builtin = @import("builtin");
const std = @import("std");
const vaxis = @import("vaxis");
const vxfw = vaxis.vxfw;
const zdu = @import("zdu");
const Cache = @import("Cache.zig");
const Scan = @import("Scan.zig");
const mem = std.mem;
const Model = @import("Model.zig").Model;
const Removal = @import("Removal.zig");

pub fn navigateInto(model: *Model) !void {
    if (model.selected >= model.entries.len) return;
    const entry = model.entries[model.selected];
    if (!entry.is_dir or !Model.isSelectableEntry(entry)) return;

    const next_cwd = try model.allocEntryPath(entry);
    errdefer model.allocator.free(next_cwd);

    const io = model.io;
    const allocator = model.allocator;
    const cache_ttl_seconds = model.cache_ttl_seconds;
    const refresh_cache = model.refresh_cache;
    const parallel = model.parallel;
    const num_threads = model.num_threads;

    const parent = try allocator.create(Model);
    errdefer allocator.destroy(parent);
    parent.* = model.*;

    model.* = .{
        .io = io,
        .allocator = allocator,
        .cwd = next_cwd,
        .parent = parent,
        .cache_ttl_seconds = cache_ttl_seconds,
        .refresh_cache = refresh_cache,
        .parallel = parallel,
        .num_threads = num_threads,
    };
    model.loadDir() catch {
        model.allocator.free(model.cwd);
        model.* = parent.*;
        model.allocator.destroy(parent);
    };
}

pub fn navigateUp(model: *Model) !void {
    if (model.parent) |parent| {
        model.freeState();
        model.* = parent.*;
        model.allocator.destroy(parent);
        if (model.needs_reload) try refresh(model);
    }
}

pub fn deleteSelected(model: *Model) !void {
    if (model.selected >= model.entries.len or model.deletion != null) return;
    const entry = model.entries[model.selected];
    if (entry.role != .item) return;
    model.cancelDelete();
    const parent = try std.Io.Dir.cwd().openDir(model.io, model.cwd, .{ .iterate = true });
    errdefer parent.close(model.io);
    const expected = try parent.statFile(model.io, entry.name, .{ .follow_symlinks = false });
    if (entry.measured) |measured| {
        if (!Removal.sameObject(measured, expected)) return error.TargetChanged;
    }
    model.confirm_delete = .{
        .name = try model.allocator.dupe(u8, entry.name),
        .parent = parent,
        .expected = expected,
    };
    model.status = null;
}

pub fn confirmDelete(model: *Model) !void {
    const confirm = model.confirm_delete orelse return;
    errdefer model.cancelDelete();
    const current = try std.Io.Dir.cwd().openDir(model.io, model.cwd, .{});
    defer current.close(model.io);
    if (!Removal.sameObject(try current.stat(model.io), try confirm.parent.stat(model.io)))
        return error.DirectoryChanged;

    const job = try model.allocator.create(Model.DeleteJob);
    errdefer model.allocator.destroy(job);
    job.* = .{ .io = model.io, .target = confirm, .cwd = model.cwd };
    job.thread = try std.Thread.spawn(.{}, Model.DeleteJob.run, .{job});
    model.confirm_delete = null;
    model.deletion = job;
}

pub fn cancelDelete(model: *Model) void {
    if (model.confirm_delete) |confirm| {
        confirm.parent.close(model.io);
        model.allocator.free(confirm.name);
        model.confirm_delete = null;
    }
}

pub fn finishDeletion(model: *Model, job: *Model.DeleteJob) void {
    const removed = job.progress.removed.load(.monotonic);
    model.status = if (job.failure) |err| @errorName(err) else if (job.cache_failed)
        "Some cached totals could not be invalidated."
    else
        null;
    model.partially_removed = if (job.failure != null) removed else 0;
    model.releaseDeletion(job);
    if (removed == 0) return;

    var cursor = model.parent;
    while (cursor) |view| : (cursor = view.parent) {
        view.needs_reload = true;
        for (view.entries) |*entry| {
            if (entry.is_dir) entry.known = false;
        }
    }
    refresh(model) catch |err| {
        if (model.status == null) model.status = @errorName(err);
    };
}

fn refresh(model: *Model) !void {
    const use_parallel = model.parallel;
    model.parallel = false;
    defer model.parallel = use_parallel;
    model.needs_reload = false;
    try model.beginLoading();
    if (model.loading) |*loading| loading.refresh_cache = true;
}
