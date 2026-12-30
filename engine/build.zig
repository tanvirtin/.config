const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const foundation = b.createModule(.{
        .root_source_file = b.path("src/foundation/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    const yaml_mod = b.createModule(.{
        .root_source_file = b.path("src/lang/yaml/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    yaml_mod.addImport("foundation", foundation);

    const schemalang = b.createModule(.{
        .root_source_file = b.path("src/lang/schema/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    schemalang.addImport("foundation", foundation);
    schemalang.addImport("yaml", yaml_mod);

    const gfx = b.createModule(.{
        .root_source_file = b.path("src/gfx/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    const exe = b.addExecutable(.{
        .name = "tin",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/tin/main.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    exe.root_module.addImport("yaml", yaml_mod);
    exe.root_module.addImport("foundation", foundation);
    exe.root_module.addImport("schemalang", schemalang);
    exe.root_module.addAnonymousImport("installer", .{ .root_source_file = b.path("../install.sh") });
    b.installArtifact(exe);

    const install_tin_step = b.step("install-tin", "Install Tin and the Vex compiler to the selected prefix");
    install_tin_step.dependOn(&b.addInstallArtifact(exe, .{}).step);

    const run_cmd = b.addRunArtifact(exe);
    run_cmd.step.dependOn(b.getInstallStep());
    run_cmd.addPassthruArgs();
    const run_step = b.step("run", "Run tin");
    run_step.dependOn(&run_cmd.step);

    const vex_exe = b.addExecutable(.{
        .name = "vex",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/lang/vex/main.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    vex_exe.root_module.addImport("foundation", foundation);
    vex_exe.root_module.addAnonymousImport("vex_buffer_rt", .{ .root_source_file = b.path("../editor/hosts/nvim/buffer.vex") });
    vex_exe.root_module.addAnonymousImport("vex_view_rt", .{ .root_source_file = b.path("../editor/hosts/nvim/view.vex") });
    vex_exe.root_module.addAnonymousImport("vex_async_rt", .{ .root_source_file = b.path("../editor/std/async.vex") });
    b.installArtifact(vex_exe);
    install_tin_step.dependOn(&b.addInstallArtifact(vex_exe, .{}).step);

    const raster_lib = b.addLibrary(.{
        .linkage = .dynamic,
        .name = "tin_raster",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/gfx/raster/ffi.zig"),
            .target = target,
            .optimize = if (optimize == .debug) .fast else optimize,
        }),
    });
    b.installArtifact(raster_lib);

    const test_yaml_exe = b.addExecutable(.{
        .name = "test_yaml_one",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/lang/yaml/one.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    test_yaml_exe.root_module.addImport("yaml", yaml_mod);

    const yaml_suite_exe = b.addExecutable(.{
        .name = "test_yaml_suite",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/lang/yaml/suite.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });

    const yaml_fixture_exe = b.addExecutable(.{
        .name = "test_yaml_fixture",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/lang/yaml/fixture.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });

    const yaml_suite_options = b.addOptions();
    yaml_suite_options.addOptionPath("suite_exe", yaml_suite_exe.getEmittedBin());
    yaml_suite_options.addOptionPath("fixture_exe", yaml_fixture_exe.getEmittedBin());

    const yaml_suite_regression = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/lang/yaml/suite_test.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    yaml_suite_regression.root_module.addOptions("build_options", yaml_suite_options);

    const unit_test = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/tin/main.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    unit_test.root_module.addImport("yaml", yaml_mod);
    unit_test.root_module.addImport("foundation", foundation);
    unit_test.root_module.addImport("schemalang", schemalang);
    unit_test.root_module.addAnonymousImport("installer", .{ .root_source_file = b.path("../install.sh") });
    const unit_run = b.addRunArtifact(unit_test);

    const expression_suite_exe = b.addExecutable(.{
        .name = "expression_suite",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/lang/schema/expression_suite_main.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    expression_suite_exe.root_module.addImport("yaml", yaml_mod);
    expression_suite_exe.root_module.addImport("foundation", foundation);

    const integration_run = b.addSystemCommand(&.{"./tests/tin/test.sh"});
    integration_run.addArtifactArg(exe);

    const expression_run = b.addRunArtifact(expression_suite_exe);
    expression_run.addFileArg(b.path("tests/lang/schema/expression_suite.yml"));

    const architecture_test = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/architecture/rules.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    const architecture_run = b.addRunArtifact(architecture_test);
    architecture_run.has_side_effects = true;
    const architecture_step = b.step("architecture", "Run Zig AST architecture rules");
    architecture_step.dependOn(&architecture_run.step);

    const vex_unit_test = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/lang/vex/compiler.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    vex_unit_test.root_module.addImport("foundation", foundation);
    vex_unit_test.root_module.addAnonymousImport("vex_buffer_rt", .{ .root_source_file = b.path("../editor/hosts/nvim/buffer.vex") });
    vex_unit_test.root_module.addAnonymousImport("vex_view_rt", .{ .root_source_file = b.path("../editor/hosts/nvim/view.vex") });
    vex_unit_test.root_module.addAnonymousImport("vex_async_rt", .{ .root_source_file = b.path("../editor/std/async.vex") });
    architecture_test.root_module.addImport("vex", vex_unit_test.root_module);
    const vex_unit_run = b.addRunArtifact(vex_unit_test);

    const vex_hardening_test = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/lang/vex/hardening.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    vex_hardening_test.root_module.addImport("vex", vex_unit_test.root_module);
    const vex_hardening_run = b.addRunArtifact(vex_hardening_test);
    vex_hardening_run.setCwd(b.path("."));

    const vex_step = b.step("test-vex", "Run Vex compiler, hardening, conformance, boot, differential, and host tests (requires headless nvim)");
    vex_step.dependOn(&vex_unit_run.step);
    vex_step.dependOn(&vex_hardening_run.step);

    const fixtures = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/lang/vex/conformance.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    fixtures.root_module.addImport("vex", vex_unit_test.root_module);
    const vex_options = b.addOptions();
    vex_options.addOption(u64, "seed", b.option(u64, "vex-seed", "Vex generator seed") orelse 0x564558);
    vex_options.addOption(u16, "programs", b.option(u16, "vex-programs", "Generated Vex programs per target") orelse 48);
    fixtures.root_module.addOptions("vex_options", vex_options);
    const fixture_run = std.Build.Step.Run.create(b, "Vex conformance fixtures");
    fixture_run.addArtifactArg(fixtures);
    fixture_run.setCwd(b.path("."));
    fixture_run.has_side_effects = true;
    vex_step.dependOn(&fixture_run.step);

    const boot = b.addSystemCommand(&.{ "nvim", "--headless", "-u", "NONE", "-i", "NONE", "-l" });
    boot.addFileArg(b.path("tests/lang/vex/boot.lua"));
    boot.addArtifactArg(vex_exe);
    boot.addDirectoryArg(b.path("../environment/config/nvim"));
    boot.addDirectoryArg(b.path("../editor"));
    vex_step.dependOn(&boot.step);

    const rattle = b.addRunArtifact(vex_exe);
    rattle.addArgs(&.{ "test", "--rattle", "500", "--differential" });
    rattle.addFileArg(b.path("tests/lang/vex/rattle.vex"));
    rattle.expectStdOutMatch("seeds=1..500 fault-probes=2749");
    rattle.expectStdOutMatch("2 passed, 0 failed");
    vex_step.dependOn(&rattle.step);

    const duplicate = b.addWriteFiles().addCopyFile(b.path("tests/lang/vex/duplicate.vex.in"), "duplicate.vex");
    for ([_][]const u8{ "--rattle", "--rattle-seed" }) |option| {
        const replay = b.addRunArtifact(vex_exe);
        replay.addArgs(&.{ "test", option, "9" });
        replay.addFileArg(duplicate);
        replay.expectExitCode(1);
        replay.expectStdErrMatch("replay --rattle-seed 9 step=6 trace=[duplicate1=8]");
        replay.expectStdErrMatch("invariant 'no duplicate' violated");
        vex_step.dependOn(&replay.step);
    }

    const fault = b.addRunArtifact(vex_exe);
    fault.addArgs(&.{ "test", "--rattle", "1" });
    fault.addFileArg(b.addWriteFiles().addCopyFile(b.path("tests/lang/vex/fault.vex.in"), "fault.vex"));
    fault.expectExitCode(1);
    fault.expectStdErrMatch("replay --rattle-seed 1 fault@await1");
    fault.expectStdErrMatch("invariant 'rollback required' violated");
    vex_step.dependOn(&fault.step);

    const protocol = b.addExecutable(.{
        .name = "vex_protocol_bfs",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/lang/vex/async_protocol_bfs.zig"),
            .target = b.graph.host,
            .optimize = optimize,
        }),
    });
    const traces = b.addRunArtifact(protocol).captureStdOut(.{});
    const worker = b.addLibrary(.{
        .name = "vex_test_worker",
        .linkage = .dynamic,
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/lang/vex/worker.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    for ([_][]const u8{ "on", "off" }) |mode| {
        const differential = b.addSystemCommand(&.{ "nvim", "--headless", "-u", "NONE", "-i", "NONE", "-l" });
        differential.addFileArg(b.path("tests/lang/vex/differential.lua"));
        differential.addArtifactArg(vex_exe);
        differential.addArg(mode);
        differential.addArtifactArg(worker);
        differential.addFileArg(traces);
        vex_step.dependOn(&differential.step);

        const lifecycle = b.addSystemCommand(&.{ "nvim", "--headless", "-u", "NONE", "-i", "NONE", "-l" });
        lifecycle.addFileArg(b.path("tests/lang/vex/hosts.lua"));
        lifecycle.addArtifactArg(vex_exe);
        lifecycle.addDirectoryArg(b.path("tests/lang/vex/fixtures/hosts"));
        lifecycle.addArg(mode);
        vex_step.dependOn(&lifecycle.step);
    }

    const strict_jit = b.option(bool, "strict-jit", "Fail Vex benchmark if any NYI trace abort occurs") orelse false;
    const bench_cmd = b.addSystemCommand(&.{ "nvim", "--headless", "-u", "NONE", "-i", "NONE", "-l" });
    bench_cmd.addFileArg(b.path("bench/vex/runner.lua"));
    bench_cmd.addArtifactArg(vex_exe);
    if (strict_jit) bench_cmd.addArg("--strict-jit");
    bench_cmd.setCwd(b.path("."));
    const bench_step = b.step("bench", "Run Vex compiler and runtime benchmarks via headless nvim");
    bench_step.dependOn(&bench_cmd.step);

    const unit_step = b.step("test-unit", "Run fast pure-Zig unit and Vex hardening tests (no Neovim dependency)");
    const test_step = b.step("test", "Run pure-Zig unit, integration, expressions, architecture, and YAML regression suites (run test-vex for headless nvim)");
    for ([_]*std.Build.Module{ foundation, yaml_mod, schemalang, gfx }) |module| {
        const run = b.addRunArtifact(b.addTest(.{ .root_module = module }));
        unit_step.dependOn(&run.step);
        test_step.dependOn(&run.step);
    }
    unit_step.dependOn(&unit_run.step);
    unit_step.dependOn(&vex_unit_run.step);
    unit_step.dependOn(&vex_hardening_run.step);

    test_step.dependOn(&unit_run.step);
    test_step.dependOn(&integration_run.step);
    test_step.dependOn(&expression_run.step);
    test_step.dependOn(&b.addRunArtifact(yaml_suite_regression).step);
    test_step.dependOn(&architecture_run.step);
    test_step.dependOn(&vex_unit_run.step);
    test_step.dependOn(&vex_hardening_run.step);

    const test_yaml_step = b.step("test-yaml", "Run YAML conformance against an explicit corpus: zig build test-yaml -- <corpus-dir>");
    const yaml_run = b.addRunArtifact(yaml_suite_exe);
    yaml_run.addArtifactArg(test_yaml_exe);
    yaml_run.addPassthruArgs();
    test_yaml_step.dependOn(&yaml_run.step);
}
