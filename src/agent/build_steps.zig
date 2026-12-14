const std = @import("std");

// Resolve environment paths at make time, including custom --prefix values.
// These integration tests run on Linux, where env can wrap the test command.
fn setPathEnvironmentVariable(run: *std.Build.Step.Run, name: []const u8, path: std.Build.LazyPath) void {
    const b = run.step.owner;
    const count = run.argv.items.len;
    run.addArg("env");
    run.addFileArg2(path, .{ .prefix = b.fmt("{s}=", .{name}), .make_absolute = true });
    std.mem.rotate(std.Build.Step.Run.Arg, run.argv.items, count);
}

/// Embeds shell integration without build.zig's options step, so the
/// standalone agent build stays independent of the GUI build graph.
fn shellIntegration(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    const files = b.addWriteFiles();
    _ = files.addCopyFile(b.path("shell-integration/bash.sh"), "bash.sh");
    _ = files.addCopyFile(b.path("shell-integration/zsh.zsh"), "zsh.zsh");
    _ = files.addCopyFile(b.path("shell-integration/fish.fish"), "fish.fish");
    const cli = @import("../cli_build_steps.zig").executable(b, target, optimize);
    _ = files.addCopyFile(cli.getEmittedBin(), "hollow-cli");
    _ = files.addCopyFile(b.path("scripts/hollow-cli"), "hollow-cli.py");
    const options = files.add("build_options.zig",
        \\pub const embedded_bash_integration = @embedFile("bash.sh");
        \\pub const embedded_zsh_integration = @embedFile("zsh.zsh");
        \\pub const embedded_fish_integration = @embedFile("fish.fish");
        \\pub const embedded_hollow_cli = @embedFile("hollow-cli");
        \\pub const embedded_hollow_cli_python = @embedFile("hollow-cli.py");
        \\pub const native_cli_required = true;
        \\
    );
    const module = b.createModule(.{
        .root_source_file = b.path("src/shell_integration.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    module.addImport("build_options", b.createModule(.{ .root_source_file = options }));
    @import("../c_build.zig").addPosix(b, module, target, optimize);
    return module;
}

fn agentModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    const module = b.createModule(.{
        .root_source_file = b.path("src/agent/main.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    const shell = shellIntegration(b, target, optimize);
    module.addImport("shell_integration", shell);
    module.addImport("posix_c", shell.import_table.get("posix_c").?);
    // glibc keeps forkpty in libutil; musl has it in libc.
    if (target.result.abi != .musl) module.linkSystemLibrary("util", .{});
    addSessionVt(b, module, target, optimize);
    return module;
}

fn addSessionVt(b: *std.Build, module: *std.Build.Module, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) void {
    // Headless VT for persistent sessions. ghostty is a URL dependency in
    // build.zig.zon (no submodules), shared with the GUI build.
    const ghostty = b.dependency("ghostty", .{
        .target = target,
        .optimize = if (optimize == .debug) .fast else optimize,
        .simd = true,
        .@"emit-lib-vt" = true,
        .@"app-runtime" = .none,
    });
    const vt = ghostty.artifact("ghostty-vt-static");
    module.linkLibrary(vt);
    const translate = b.addTranslateC(.{
        .root_source_file = b.path("src/term/ghostty_bindings.h"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    translate.addIncludePath(vt.getEmittedIncludeTree());
    translate.defineCMacro("GHOSTTY_STATIC", "");
    module.addImport("ghostty_c", translate.createModule());
    // Binary snapshots are only exchanged between identical ghostty packages;
    // the version string alone does not change between dev builds.
    @import("../c_build.zig").addSessionIdentity(b, module, ghostty.builder);
}

pub fn add(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) void {
    const windows_owner_step = b.step("session-owner-windows", "Build the headless Windows session owner");
    const keepalive_tests = b.step("test-session-windows-keepalive", "Run bounded Windows WSL keeper mechanism tests");
    const wsl_keepalive_tests = b.step("test-session-wsl-keepalive", "Qualify Windows-owned keepalives against an explicitly supplied private WSL fixture");
    const windows_owner_tests = b.step("test-session-windows-owner", "Run isolated Windows named-pipe session owner lifecycle tests");
    const native_windows_tests = b.step("test-session-native-windows", "Run native-local asynchronous Windows session transport and open tests");
    if (target.result.os.tag == .windows and target.result.cpu.arch == .x86_64) {
        const keeper_module = b.createModule(.{
            .root_source_file = b.path("src/session_windows_keepalive_test.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        });
        keeper_module.linkSystemLibrary("advapi32", .{});
        const keeper_run = b.addRunArtifact(b.addTest(.{ .root_module = keeper_module }));
        keeper_run.has_side_effects = true;
        keepalive_tests.dependOn(&keeper_run.step);
        const owner_module = b.createModule(.{
            .root_source_file = b.path("src/session_owner_windows.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        });
        owner_module.linkSystemLibrary("advapi32", .{});
        const owner_options = b.addOptions();
        owner_options.addOption([]const u8, "embedded_powershell_integration", @embedFile("../../shell-integration/powershell.ps1"));
        owner_module.addOptions("build_options", owner_options);
        addSessionVt(b, owner_module, target, optimize);
        const owner = b.addExecutable(.{ .name = "hollow-agent", .root_module = owner_module });
        b.addNamedLazyPath("windows_session_owner", owner.getEmittedBin());
        const install_owner = b.addInstallArtifact(owner, .{
            .dest_dir = .{ .override = .{ .custom = "agents/windows-x86_64" } },
        });
        windows_owner_step.dependOn(&install_owner.step);
        b.getInstallStep().dependOn(&install_owner.step);
        const options = b.addOptions();
        options.addOptionPath("windows_owner_exe", owner.getEmittedBin());
        const keepalive_test_agent = b.option([]const u8, "keepalive-test-agent", "Absolute guest agent for isolated Windows-to-WSL keeper qualification");
        const keepalive_test_distro = b.option([]const u8, "keepalive-test-distro", "Explicit distro for isolated Windows-to-WSL keeper qualification");
        options.addOption(?[]const u8, "keepalive_test_agent", keepalive_test_agent);
        options.addOption(?[]const u8, "keepalive_test_distro", keepalive_test_distro);
        options.addOption([]const u8, "embedded_powershell_integration", @embedFile("../../shell-integration/powershell.ps1"));
        const module = b.createModule(.{
            .root_source_file = b.path("src/session_windows_owner_test.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        });
        module.linkSystemLibrary("advapi32", .{});
        module.addOptions("build_options", options);
        addSessionVt(b, module, target, optimize);
        const run = b.addRunArtifact(b.addTest(.{ .root_module = module }));
        run.has_side_effects = true;
        windows_owner_tests.dependOn(&run.step);
        const native_module = b.createModule(.{
            .root_source_file = b.path("src/session_native_windows_test.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        });
        native_module.linkSystemLibrary("advapi32", .{});
        // A real, same-protocol replacement image for live-owner upgrade tests.
        const upgrade_optimize: std.builtin.OptimizeMode = if (optimize == .fast) .safe else .fast;
        const upgrade_module = b.createModule(.{
            .root_source_file = b.path("src/session_owner_windows.zig"),
            .target = target,
            .optimize = upgrade_optimize,
            .link_libc = true,
        });
        upgrade_module.linkSystemLibrary("advapi32", .{});
        upgrade_module.addOptions("build_options", owner_options);
        addSessionVt(b, upgrade_module, target, upgrade_optimize);
        const upgrade_owner = b.addExecutable(.{ .name = "hollow-agent", .root_module = upgrade_module });
        const native_options = b.addOptions();
        native_options.addOptionPath("windows_owner_exe", owner.getEmittedBin());
        native_options.addOptionPath("upgrade_owner_exe", upgrade_owner.getEmittedBin());
        native_options.addOption([]const u8, "embedded_powershell_integration", @embedFile("../../shell-integration/powershell.ps1"));
        native_options.addOption(?[]const u8, "keepalive_test_agent", keepalive_test_agent);
        native_options.addOption(?[]const u8, "keepalive_test_distro", keepalive_test_distro);
        native_module.addOptions("build_options", native_options);
        addSessionVt(b, native_module, target, optimize);
        const native_run = b.addRunArtifact(b.addTest(.{ .root_module = native_module }));
        native_run.has_side_effects = true;
        native_windows_tests.dependOn(&native_run.step);
        const wsl_run = b.addRunArtifact(b.addTest(.{ .root_module = native_module, .filters = &.{ "WSL keepalive", "WSL keeper failure" } }));
        wsl_run.has_side_effects = true;
        wsl_keepalive_tests.dependOn(&wsl_run.step);
    } else {
        const fail = b.addFail("Windows session owner requires -Dtarget=x86_64-windows-gnu (or native x86_64 Windows)");
        windows_owner_step.dependOn(&fail.step);
        keepalive_tests.dependOn(&fail.step);
        wsl_keepalive_tests.dependOn(&fail.step);
        windows_owner_tests.dependOn(&fail.step);
        native_windows_tests.dependOn(&fail.step);
    }
    const windows_pty_step = b.step("test-session-windows-pty", "Run headless Windows ConPTY session job lifecycle tests");
    const windows_pane_step = b.step("test-session-windows-pane", "Run headless Windows owner pane and terminal snapshot tests");
    if (target.result.os.tag == .windows) {
        const options = b.addOptions();
        options.addOption([]const u8, "embedded_powershell_integration", @embedFile("../../shell-integration/powershell.ps1"));
        const module = b.createModule(.{
            .root_source_file = b.path("src/session_windows_pty_test.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        });
        module.addOptions("build_options", options);
        const run = b.addRunArtifact(b.addTest(.{ .root_module = module }));
        run.has_side_effects = true;
        windows_pty_step.dependOn(&run.step);
        const pane_module = b.createModule(.{
            .root_source_file = b.path("src/session_windows_pane_test.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        });
        pane_module.addOptions("build_options", options);
        addSessionVt(b, pane_module, target, optimize);
        const pane_run = b.addRunArtifact(b.addTest(.{ .root_module = pane_module }));
        pane_run.has_side_effects = true;
        windows_pane_step.dependOn(&pane_run.step);
    } else {
        windows_pty_step.dependOn(&b.addFail("test-session-windows-pty requires a Windows target (-Dtarget=x86_64-windows-gnu from WSL)").step);
        windows_pane_step.dependOn(&b.addFail("test-session-windows-pane requires a Windows target (-Dtarget=x86_64-windows-gnu from WSL)").step);
    }
    const agent_step = b.step("agent", "Build the standalone Linux musl agent for the selected architecture");
    if (target.result.cpu.arch != .x86_64 and target.result.cpu.arch != .aarch64) {
        agent_step.dependOn(&b.addFail("hollow-agent supports only x86_64 and aarch64 Linux targets").step);
    }
    const all_step = b.step("agent-all", "Cross-build x86_64 and aarch64 Linux musl agents");
    const manifest = b.addSystemCommand(&.{"python3"});
    manifest.addFileArg(b.path("scripts/agent_manifest.py"));
    const manifest_file = manifest.addOutputFileArg("SHA256SUMS");
    inline for (.{ std.Target.Cpu.Arch.x86_64, std.Target.Cpu.Arch.aarch64 }) |arch| {
        const agent_target = b.resolveTargetQuery(.{ .cpu_arch = arch, .os_tag = .linux, .abi = .musl });
        const exe = b.addExecutable(.{ .name = "hollow-agent", .root_module = agentModule(b, agent_target, optimize), .linkage = .static });
        // Hash immutable compiler output, not an installed path selected by
        // addArtifactArg while parallel install steps are still running.
        manifest.addFileArg(exe.getEmittedBin());
        const packaged = b.addInstallArtifact(exe, .{ .dest_dir = .{ .override = .{ .custom = "agents/linux-" ++ @tagName(arch) } } });
        all_step.dependOn(&packaged.step);
        if (target.result.cpu.arch == arch) {
            const installed = b.addInstallArtifact(exe, .{});
            agent_step.dependOn(&installed.step);
        }
    }
    const install_manifest = b.addInstallFile(manifest_file, "agents/SHA256SUMS");
    all_step.dependOn(&install_manifest.step);
    // Guest management is a default capability, not a separately prepared add-on.
    b.getInstallStep().dependOn(all_step);
    // The remaining tests construct POSIX-only native agent modules. Windows
    // can run the independent ConPTY target without constructing those modules.
    if (b.graph.host.result.os.tag == .windows) return;
    const tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/agent/protocol.zig"),
        .target = b.graph.host,
        .optimize = optimize,
    }) });
    const run_tests = b.addRunArtifact(tests);
    const protocol_step = b.step("test-agent", "Run GUI-independent agent protocol tests");
    protocol_step.dependOn(&run_tests.step);
    const cli_bundle_tests = b.addTest(.{ .root_module = shellIntegration(b, b.graph.host, optimize) });
    b.step("test-cli-bundle", "Verify architecture-matched native CLI embedding in agent shell bundles").dependOn(&b.addRunArtifact(cli_bundle_tests).step);
    const pty_protocol_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/agent/pty_protocol.zig"),
        .target = b.graph.host,
        .optimize = optimize,
    }) });
    protocol_step.dependOn(&b.addRunArtifact(pty_protocol_tests).step);
    const session_protocol_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/agent/session_protocol.zig"),
        .target = b.graph.host,
        .optimize = optimize,
    }) });
    protocol_step.dependOn(&b.addRunArtifact(session_protocol_tests).step);
    const loop_tests = b.addTest(.{ .root_module = agentModule(b, b.graph.host, optimize) });
    b.step("test-agent-loop", "Run agent RPC loop and PTY helper unit tests").dependOn(&b.addRunArtifact(loop_tests).step);
    const fs_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/agent/fs.zig"),
        .target = b.graph.host,
        .optimize = optimize,
        .link_libc = true,
    }) });
    const run_fs_tests = b.addRunArtifact(fs_tests);
    @import("../c_build.zig").addPosix(b, fs_tests.root_module, b.graph.host, optimize);
    b.step("test-agent-fs", "Run GUI-independent agent filesystem tests").dependOn(&run_fs_tests.step);
    const host_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/host_transport.zig"),
        .target = b.graph.host,
        .optimize = optimize,
        .link_libc = true,
    }) });
    const run_host_tests = b.addRunArtifact(host_tests);
    @import("../c_build.zig").addPosix(b, host_tests.root_module, b.graph.host, optimize);
    run_host_tests.has_side_effects = true;
    // Tests use the freshly built native agent, never a stale installed binary.
    const native_target = b.resolveTargetQuery(.{ .cpu_arch = b.graph.host.result.cpu.arch, .os_tag = .linux, .abi = .musl });
    const native_agent = b.addExecutable(.{ .name = "hollow-agent-test", .root_module = agentModule(b, native_target, optimize), .linkage = .static });
    const install_test_agent = b.addInstallArtifact(native_agent, .{ .dest_dir = .{ .override = .{ .custom = "host-test" } } });
    setPathEnvironmentVariable(run_host_tests, "HOLLOW_TEST_AGENT", b.graph.path(.install_prefix, "host-test/hollow-agent-test"));
    run_host_tests.step.dependOn(&install_test_agent.step);
    b.step("test-host-transport", "Run persistent transport integration tests against a native Linux agent").dependOn(&run_host_tests.step);
    const pty_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/agent_pty_test.zig"),
        .target = b.graph.host,
        .optimize = optimize,
        .link_libc = true,
    }) });
    const run_pty_tests = b.addRunArtifact(pty_tests);
    @import("../c_build.zig").addPosix(b, pty_tests.root_module, b.graph.host, optimize);
    run_pty_tests.has_side_effects = true;
    setPathEnvironmentVariable(run_pty_tests, "HOLLOW_TEST_AGENT", b.graph.path(.install_prefix, "host-test/hollow-agent-test"));
    run_pty_tests.step.dependOn(&install_test_agent.step);
    b.step("test-agent-pty", "Run agent PTY client tests against a native Linux agent").dependOn(&run_pty_tests.step);
    const session_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/session_transport_test.zig"),
        .target = b.graph.host,
        .optimize = optimize,
        .link_libc = true,
    }) });
    @import("../c_build.zig").addPosix(b, session_tests.root_module, b.graph.host, optimize);
    const run_session_tests = b.addRunArtifact(session_tests);
    run_session_tests.has_side_effects = true;
    setPathEnvironmentVariable(run_session_tests, "HOLLOW_TEST_AGENT", b.graph.path(.install_prefix, "host-test/hollow-agent-test"));
    run_session_tests.step.dependOn(&install_test_agent.step);
    b.step("test-session-transport", "Run bounded session client and connector lifecycle tests").dependOn(&run_session_tests.step);
    const pane_bench = b.addExecutable(.{ .name = "hollow-agent-pane-bench", .root_module = b.createModule(.{
        .root_source_file = b.path("src/agent_pane_bench.zig"),
        .target = b.graph.host,
        .optimize = optimize,
        .link_libc = true,
    }) });
    @import("../c_build.zig").addPosix(b, pane_bench.root_module, b.graph.host, optimize);
    b.step("agent-pane-bench", "Build native pane-adapter startup, frame-drain, and backlog diagnostics").dependOn(&b.addInstallArtifact(pane_bench, .{}).step);
    const pane_bench_tests = b.addSystemCommand(&.{"python3"});
    pane_bench_tests.addFileArg(b.path("scripts/test_agent_pane_bench.py"));
    setPathEnvironmentVariable(pane_bench_tests, "HOLLOW_TEST_AGENT", b.graph.path(.install_prefix, "host-test/hollow-agent-test"));
    setPathEnvironmentVariable(pane_bench_tests, "HOLLOW_TEST_PANE_BENCH", b.graph.path(.install_bin, "hollow-agent-pane-bench"));
    pane_bench_tests.step.dependOn(&install_test_agent.step);
    pane_bench_tests.step.dependOn(&b.addInstallArtifact(pane_bench, .{}).step);
    pane_bench_tests.has_side_effects = true;
    b.step("test-agent-pane-bench", "Smoke native pane-adapter startup and frame-drain diagnostics").dependOn(&pane_bench_tests.step);
    const mux_test_step = b.step("test-agent-mux", "Run headless mux tests with inline, 2/4 readers, and single/paired jobs");
    inline for (.{ .{ "0", "1" }, .{ "2", "1" }, .{ "4", "1" }, .{ "2", "2" }, .{ "4", "2" } }) |config| {
        const mux_tests = b.addSystemCommand(&.{"python3"});
        mux_tests.addFileArg(b.path("scripts/test_agent_mux.py"));
        mux_tests.has_side_effects = true;
        setPathEnvironmentVariable(mux_tests, "HOLLOW_TEST_AGENT", b.graph.path(.install_prefix, "host-test/hollow-agent-test"));
        mux_tests.setEnvironmentVariable("HOLLOW_MUX_READ_WORKERS", config[0]);
        mux_tests.setEnvironmentVariable("HOLLOW_MUX_READ_BATCH_JOBS", config[1]);
        mux_tests.step.dependOn(&install_test_agent.step);
        mux_test_step.dependOn(&mux_tests.step);
    }
    const operation_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/host_operations.zig"),
        .target = b.graph.host,
        .optimize = optimize,
        .link_libc = true,
    }) });
    b.step("test-host-operations", "Run byte-safe typed host operation tests").dependOn(&b.addRunArtifact(operation_tests).step);
    @import("../c_build.zig").addPosix(b, operation_tests.root_module, b.graph.host, optimize);
    const manager_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/host_manager_test.zig"),
        .target = b.graph.host,
        .optimize = optimize,
        .link_libc = true,
    }) });
    const run_manager_tests = b.addRunArtifact(manager_tests);
    @import("../c_build.zig").addPosix(b, manager_tests.root_module, b.graph.host, optimize);
    run_manager_tests.has_side_effects = true;
    setPathEnvironmentVariable(run_manager_tests, "HOLLOW_TEST_AGENT", b.graph.path(.install_prefix, "host-test/hollow-agent-test"));
    run_manager_tests.step.dependOn(&install_test_agent.step);
    b.step("test-host-manager", "Run bounded HostManager lifecycle integration tests").dependOn(&run_manager_tests.step);
    const local_step = b.step("test-host-local", "Run native-local filesystem/process and dispatch tests");
    inline for (.{ "src/host_local_test.zig", "src/host_local_manager_test.zig" }) |root| {
        const local_tests = b.addTest(.{ .root_module = b.createModule(.{
            .root_source_file = b.path(root),
            .target = b.graph.host,
            .optimize = optimize,
            .link_libc = true,
        }) });
        const run_local_tests = b.addRunArtifact(local_tests);
        @import("../c_build.zig").addPosix(b, local_tests.root_module, b.graph.host, optimize);
        run_local_tests.has_side_effects = true;
        local_step.dependOn(&run_local_tests.step);
    }

    // Optional headless test: requires Lua 5.1-compatible headers/library, not
    // GUI dependencies or submodules. CI supplies LuaJIT; plain Lua 5.1 works too.
    const lua_module = b.createModule(.{
        .root_source_file = b.path("src/host_lua_test.zig"),
        .target = b.graph.host,
        .optimize = optimize,
        .link_libc = true,
    });
    const lua_include = b.graph.cwdRelativePath(b.option([]const u8, "host-lua-include", "Lua 5.1-compatible API include directory") orelse "/usr/include/luajit-2.1");
    const lua_translate = b.addTranslateC(.{
        .root_source_file = b.path("src/lua_bindings.h"),
        .target = b.graph.host,
        .optimize = optimize,
        .link_libc = true,
    });
    lua_translate.addIncludePath(lua_include);
    lua_module.addImport("lua_c", lua_translate.createModule());
    @import("../c_build.zig").addPosix(b, lua_module, b.graph.host, optimize);
    if (b.option([]const u8, "host-lua-object", "Explicit Lua 5.1-compatible library file")) |path| {
        lua_module.addObjectFile(.{ .cwd_relative = path });
    } else lua_module.linkSystemLibrary("luajit-5.1", .{});
    if (b.graph.host.result.os.tag == .linux) {
        lua_module.linkSystemLibrary("m", .{});
        lua_module.linkSystemLibrary("dl", .{});
    }
    const lua_tests = b.addTest(.{ .root_module = lua_module });
    // Execute the installed test runner, not its compiler-cache copy, to test
    // the real executable-relative prefix/bin + prefix/agents discovery layout.
    const install_lua_tests = b.addInstallArtifact(lua_tests, .{
        .dest_dir = .{ .override = .bin },
        .dest_sub_path = "host-lua-test",
    });
    const run_lua_tests = b.addRunFile(b.graph.path(.install_bin, "host-lua-test"));
    run_lua_tests.has_side_effects = true;
    run_lua_tests.step.dependOn(&install_lua_tests.step);
    run_lua_tests.step.dependOn(all_step);
    setPathEnvironmentVariable(run_lua_tests, "HOLLOW_TEST_AGENT", b.graph.path(.install_prefix, "host-test/hollow-agent-test"));
    run_lua_tests.step.dependOn(&install_test_agent.step);
    b.step("test-host-lua", "Run headless Lua promises through native HostManager and a real agent").dependOn(&run_lua_tests.step);

    const flat_runner = b.addInstallArtifact(lua_tests, .{
        .dest_dir = .{ .override = .{ .custom = "bundle-test" } },
        .dest_sub_path = "host-lua-test",
    });
    const flat_agents = b.addInstallDirectory(.{
        .source_dir = b.graph.path(.install_prefix, "agents"),
        .install_dir = .prefix,
        .install_subdir = "bundle-test/agents",
    });
    flat_agents.step.dependOn(all_step);
    const run_flat = b.addRunFile(b.graph.path(.install_prefix, "bundle-test/host-lua-test"));
    run_flat.has_side_effects = true;
    setPathEnvironmentVariable(run_flat, "HOLLOW_TEST_AGENT", b.graph.path(.install_prefix, "host-test/hollow-agent-test"));
    run_flat.step.dependOn(&install_test_agent.step);
    run_flat.step.dependOn(&flat_runner.step);
    run_flat.step.dependOn(&flat_agents.step);
    b.step("test-host-lua-flat", "Run native Lua tests from a flat executable plus agents release layout").dependOn(&run_flat.step);
}
