const std = @import("std");
const mem = std.mem;

pub const TimeoutRule = struct {
    /// Timeout in milliseconds, or -1 if disabled (timeout <= 0).
    timeout_ms: i32,
    idle_cmd: ?[]const u8 = null,
    resume_cmd: ?[]const u8 = null,
    is_idlehint: bool = false,
};

pub const IdleConfig = struct {
    allocator: mem.Allocator,
    show_help: bool = false,
    show_version: bool = false,
    debug: bool = false,
    wait_for_cmd: bool = false,
    seat_name: ?[]const u8 = null,
    config_path: ?[]const u8 = null,
    before_sleep_cmd: ?[]const u8 = null,
    after_resume_cmd: ?[]const u8 = null,
    lock_cmd: ?[]const u8 = null,
    unlock_cmd: ?[]const u8 = null,
    has_idlehint: bool = false,
    timeouts: std.ArrayList(TimeoutRule) = .empty,
    /// Owns all duplicated strings created during CLI/config parsing.
    owned_strings: std.ArrayList([]const u8) = .empty,

    pub fn init(allocator: mem.Allocator) IdleConfig {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *IdleConfig) void {
        for (self.owned_strings.items) |s| {
            self.allocator.free(s);
        }
        self.owned_strings.deinit(self.allocator);
        self.timeouts.deinit(self.allocator);
    }

    pub fn needsLogind(self: *const IdleConfig) bool {
        return self.before_sleep_cmd != null or
            self.after_resume_cmd != null or
            self.lock_cmd != null or
            self.unlock_cmd != null or
            self.has_idlehint;
    }

    pub fn hasAnyAction(self: *const IdleConfig) bool {
        return self.timeouts.items.len > 0 or
            self.before_sleep_cmd != null or
            self.after_resume_cmd != null or
            self.lock_cmd != null or
            self.unlock_cmd != null;
    }

    fn dupeStr(self: *IdleConfig, s: []const u8) ![]const u8 {
        const copy = try self.allocator.dupe(u8, s);
        errdefer self.allocator.free(copy);
        try self.owned_strings.append(self.allocator, copy);
        return copy;
    }
};

pub const ParseError = error{
    MissingOptionValue,
    UnknownOption,
    UnknownCommand,
    MissingCommandArg,
    InvalidTimeout,
    DuplicateIdlehint,
    UnterminatedQuote,
    OutOfMemory,
};

/// Parses swayidle-compatible CLI arguments (excluding argv[0]).
pub fn parseCliArgs(cfg: *IdleConfig, args: []const []const u8) ParseError!void {
    var i: usize = 0;

    // Leading short/long flags (matching swayidle getopt order, plus -version)
    while (i < args.len) {
        const arg = args[i];
        if (arg.len < 2 or arg[0] != '-') break;
        if (mem.eql(u8, arg, "--")) {
            i += 1;
            break;
        }
        if (mem.eql(u8, arg, "-h") or mem.eql(u8, arg, "--help")) {
            cfg.show_help = true;
            return;
        } else if (mem.eql(u8, arg, "-v") or mem.eql(u8, arg, "-version") or mem.eql(u8, arg, "--version")) {
            cfg.show_version = true;
            return;
        } else if (mem.eql(u8, arg, "-d")) {
            cfg.debug = true;
            i += 1;
        } else if (mem.eql(u8, arg, "-w")) {
            cfg.wait_for_cmd = true;
            i += 1;
        } else if (mem.eql(u8, arg, "-C")) {
            if (i + 1 >= args.len) return error.MissingOptionValue;
            cfg.config_path = try cfg.dupeStr(args[i + 1]);
            i += 2;
        } else if (mem.eql(u8, arg, "-S")) {
            if (i + 1 >= args.len) return error.MissingOptionValue;
            cfg.seat_name = try cfg.dupeStr(args[i + 1]);
            i += 2;
        } else {
            return error.UnknownOption;
        }
    }

    try parseEventTokens(cfg, args[i..]);
}

/// Parses swayidle-compatible config file text line by line.
pub fn parseConfigText(cfg: *IdleConfig, text: []const u8) ParseError!void {
    var line_it = mem.splitScalar(u8, text, '\n');
    var tokens: std.ArrayList([]u8) = .empty;
    defer {
        for (tokens.items) |tok| cfg.allocator.free(tok);
        tokens.deinit(cfg.allocator);
    }

    while (line_it.next()) |raw_line| {
        const line = mem.trim(u8, raw_line, " \t\r");
        if (line.len == 0 or line[0] == '#') continue;

        for (tokens.items) |tok| cfg.allocator.free(tok);
        tokens.clearRetainingCapacity();

        try tokenizeConfigLine(cfg.allocator, line, &tokens);
        if (tokens.items.len == 0) continue;

        try parseEventTokens(cfg, tokens.items);
    }
}

fn parseEventTokens(cfg: *IdleConfig, tokens: []const []const u8) ParseError!void {
    var i: usize = 0;
    while (i < tokens.len) {
        const kw = tokens[i];
        if (mem.eql(u8, kw, "timeout")) {
            if (i + 2 >= tokens.len) return error.MissingCommandArg;
            const timeout_ms = try parseTimeoutSeconds(tokens[i + 1]);
            const idle_cmd = try cfg.dupeStr(tokens[i + 2]);
            var resume_cmd: ?[]const u8 = null;
            var consumed: usize = 3;
            if (i + 3 < tokens.len and mem.eql(u8, tokens[i + 3], "resume")) {
                if (i + 4 >= tokens.len) return error.MissingCommandArg;
                resume_cmd = try cfg.dupeStr(tokens[i + 4]);
                consumed = 5;
            }
            try cfg.timeouts.append(cfg.allocator, .{
                .timeout_ms = timeout_ms,
                .idle_cmd = idle_cmd,
                .resume_cmd = resume_cmd,
                .is_idlehint = false,
            });
            i += consumed;
        } else if (mem.eql(u8, kw, "before-sleep")) {
            if (i + 1 >= tokens.len) return error.MissingCommandArg;
            cfg.before_sleep_cmd = try cfg.dupeStr(tokens[i + 1]);
            i += 2;
        } else if (mem.eql(u8, kw, "after-resume")) {
            if (i + 1 >= tokens.len) return error.MissingCommandArg;
            cfg.after_resume_cmd = try cfg.dupeStr(tokens[i + 1]);
            i += 2;
        } else if (mem.eql(u8, kw, "lock")) {
            if (i + 1 >= tokens.len) return error.MissingCommandArg;
            cfg.lock_cmd = try cfg.dupeStr(tokens[i + 1]);
            i += 2;
        } else if (mem.eql(u8, kw, "unlock")) {
            if (i + 1 >= tokens.len) return error.MissingCommandArg;
            cfg.unlock_cmd = try cfg.dupeStr(tokens[i + 1]);
            i += 2;
        } else if (mem.eql(u8, kw, "idlehint")) {
            if (cfg.has_idlehint) return error.DuplicateIdlehint;
            if (i + 1 >= tokens.len) return error.MissingCommandArg;
            const timeout_ms = try parseTimeoutSeconds(tokens[i + 1]);
            try cfg.timeouts.append(cfg.allocator, .{
                .timeout_ms = timeout_ms,
                .is_idlehint = true,
            });
            cfg.has_idlehint = true;
            i += 2;
        } else {
            return error.UnknownCommand;
        }
    }
}

fn parseTimeoutSeconds(raw: []const u8) ParseError!i32 {
    const secs = std.fmt.parseInt(i64, raw, 10) catch return error.InvalidTimeout;
    if (secs <= 0) return -1;
    const ms = std.math.mul(i64, secs, 1000) catch return error.InvalidTimeout;
    return std.math.cast(i32, ms) orelse error.InvalidTimeout;
}

/// Shell-like tokenizer for config file lines supporting single/double quotes and backslash escapes.
fn tokenizeConfigLine(allocator: mem.Allocator, line: []const u8, out: *std.ArrayList([]u8)) ParseError!void {
    var buf: std.ArrayList(u8) = .empty;
    defer buf.deinit(allocator);

    var i: usize = 0;
    while (i < line.len) {
        while (i < line.len and (line[i] == ' ' or line[i] == '\t')) : (i += 1) {}
        if (i >= line.len) break;

        buf.clearRetainingCapacity();
        var quote: u8 = 0;

        while (i < line.len) {
            const c = line[i];
            if (quote == 0) {
                if (c == ' ' or c == '\t') break;
                if (c == '\'' or c == '"') {
                    quote = c;
                    i += 1;
                    continue;
                }
                if (c == '\\' and i + 1 < line.len) {
                    i += 1;
                    try buf.append(allocator, line[i]);
                    i += 1;
                    continue;
                }
                try buf.append(allocator, c);
                i += 1;
            } else if (quote == '\'') {
                if (c == '\'') {
                    quote = 0;
                    i += 1;
                    continue;
                }
                try buf.append(allocator, c);
                i += 1;
            } else {
                // Double quotes
                if (c == '"') {
                    quote = 0;
                    i += 1;
                    continue;
                }
                if (c == '\\' and i + 1 < line.len) {
                    const next = line[i + 1];
                    if (next == '"' or next == '\\' or next == '$' or next == '`') {
                        i += 1;
                        try buf.append(allocator, line[i]);
                        i += 1;
                        continue;
                    }
                }
                try buf.append(allocator, c);
                i += 1;
            }
        }

        if (quote != 0) return error.UnterminatedQuote;
        const owned = try allocator.dupe(u8, buf.items);
        errdefer allocator.free(owned);
        try out.append(allocator, owned);
    }
}

test "parseCliArgs parses typical ziui-session invocation" {
    var cfg = IdleConfig.init(std.testing.allocator);
    defer cfg.deinit();

    const args = [_][]const u8{
        "-w",
        "timeout",
        "300",
        "waylock -ignore-empty-password",
        "timeout",
        "600",
        "wlopm --off \"*\"",
        "resume",
        "wlopm --on \"*\"",
        "before-sleep",
        "waylock -ignore-empty-password",
    };

    try parseCliArgs(&cfg, &args);
    try std.testing.expect(cfg.wait_for_cmd);
    try std.testing.expect(cfg.needsLogind());
    try std.testing.expect(cfg.hasAnyAction());
    try std.testing.expectEqual(@as(usize, 2), cfg.timeouts.items.len);

    try std.testing.expectEqual(@as(i32, 300_000), cfg.timeouts.items[0].timeout_ms);
    try std.testing.expectEqualStrings("waylock -ignore-empty-password", cfg.timeouts.items[0].idle_cmd.?);
    try std.testing.expect(cfg.timeouts.items[0].resume_cmd == null);

    try std.testing.expectEqual(@as(i32, 600_000), cfg.timeouts.items[1].timeout_ms);
    try std.testing.expectEqualStrings("wlopm --off \"*\"", cfg.timeouts.items[1].idle_cmd.?);
    try std.testing.expectEqualStrings("wlopm --on \"*\"", cfg.timeouts.items[1].resume_cmd.?);

    try std.testing.expectEqualStrings("waylock -ignore-empty-password", cfg.before_sleep_cmd.?);
}

test "parseConfigText handles comments quotes and logind hooks" {
    var cfg = IdleConfig.init(std.testing.allocator);
    defer cfg.deinit();

    const text =
        \\# Example ziui-idle config
        \\timeout 300 'waylock -ignore-empty-password'
        \\timeout 600 "wlopm --off '*'" resume "wlopm --on '*'"
        \\before-sleep 'waylock -ignore-empty-password'
        \\after-resume 'wlopm --on "*"'
        \\lock 'waylock'
        \\unlock 'notify-send unlocked'
        \\idlehint 120
    ;

    try parseConfigText(&cfg, text);
    try std.testing.expectEqual(@as(usize, 3), cfg.timeouts.items.len);
    try std.testing.expectEqual(@as(i32, 300_000), cfg.timeouts.items[0].timeout_ms);
    try std.testing.expectEqualStrings("waylock -ignore-empty-password", cfg.timeouts.items[0].idle_cmd.?);
    try std.testing.expectEqualStrings("wlopm --off '*'", cfg.timeouts.items[1].idle_cmd.?);
    try std.testing.expectEqualStrings("wlopm --on '*'", cfg.timeouts.items[1].resume_cmd.?);
    try std.testing.expect(cfg.timeouts.items[2].is_idlehint);
    try std.testing.expectEqual(@as(i32, 120_000), cfg.timeouts.items[2].timeout_ms);
    try std.testing.expect(cfg.has_idlehint);
    try std.testing.expectEqualStrings("waylock", cfg.lock_cmd.?);
    try std.testing.expectEqualStrings("notify-send unlocked", cfg.unlock_cmd.?);
    try std.testing.expectEqualStrings("wlopm --on \"*\"", cfg.after_resume_cmd.?);
}

test "parseCliArgs rejects invalid options and duplicate idlehint" {
    var cfg = IdleConfig.init(std.testing.allocator);
    defer cfg.deinit();

    try std.testing.expectError(error.UnknownOption, parseCliArgs(&cfg, &.{"-z"}));
    try std.testing.expectError(error.InvalidTimeout, parseCliArgs(&cfg, &.{ "timeout", "abc", "true" }));
    try std.testing.expectError(error.MissingCommandArg, parseCliArgs(&cfg, &.{ "timeout", "10", "true", "resume" }));
    try std.testing.expectError(error.DuplicateIdlehint, parseCliArgs(&cfg, &.{ "idlehint", "10", "idlehint", "20" }));
}

test "parseCliArgs handles disabled timeout 0 and -C/-S flags" {
    var cfg = IdleConfig.init(std.testing.allocator);
    defer cfg.deinit();

    const args = [_][]const u8{
        "-C",
        "/tmp/custom.conf",
        "-S",
        "seat0",
        "timeout",
        "0",
        "true",
    };
    try parseCliArgs(&cfg, &args);
    try std.testing.expectEqualStrings("/tmp/custom.conf", cfg.config_path.?);
    try std.testing.expectEqualStrings("seat0", cfg.seat_name.?);
    try std.testing.expectEqual(@as(usize, 1), cfg.timeouts.items.len);
    try std.testing.expectEqual(@as(i32, -1), cfg.timeouts.items[0].timeout_ms);
}
