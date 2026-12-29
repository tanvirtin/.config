const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const yaml_mod = b.createModule(.{
        .root_source_file = b.path("src/lib/yaml.zig"),
    });

    const exe = b.addExecutable(.{
        .name = "tin",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    exe.root_module.addImport("yaml", yaml_mod);
    exe.root_module.addAnonymousImport("installer", .{ .root_source_file = b.path("../install.sh") });
    b.installArtifact(exe);
    const install_tin_step = b.step("install-tin", "Install only Tin to the selected prefix");
    install_tin_step.dependOn(&b.addInstallArtifact(exe, .{}).step);

    const run_cmd = b.addRunArtifact(exe);
    run_cmd.step.dependOn(b.getInstallStep());
    run_cmd.addPassthruArgs();

    const test_yaml_exe = b.addExecutable(.{
        .name = "test_yaml_one",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/test_yaml_one.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    test_yaml_exe.root_module.addImport("yaml", yaml_mod);

    const yaml_suite_exe = b.addExecutable(.{
        .name = "test_yaml_suite",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/test_yaml_suite.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });

    const yaml_fixture_exe = b.addExecutable(.{
        .name = "test_yaml_fixture",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/test_yaml_fixture.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });

    const yaml_suite_options = b.addOptions();
    yaml_suite_options.addOptionPath("suite_exe", yaml_suite_exe.getEmittedBin());
    yaml_suite_options.addOptionPath("fixture_exe", yaml_fixture_exe.getEmittedBin());

    const yaml_suite_regression = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/test_yaml_suite_test.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    yaml_suite_regression.root_module.addOptions("build_options", yaml_suite_options);

    const run_step = b.step("run", "Run tin");
    run_step.dependOn(&run_cmd.step);

    const unit_test = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    unit_test.root_module.addImport("yaml", yaml_mod);
    unit_test.root_module.addAnonymousImport("installer", .{ .root_source_file = b.path("../install.sh") });

    const expression_suite_exe = b.addExecutable(.{
        .name = "expression_suite",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/expression_suite_main.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    expression_suite_exe.root_module.addImport("yaml", yaml_mod);

    const unit_run = b.addRunArtifact(unit_test);

    const integration_run = b.addSystemCommand(&.{"./tests/test.sh"});
    integration_run.addArtifactArg(exe);

    const expression_run = b.addRunArtifact(expression_suite_exe);
    expression_run.addFileArg(b.path("tests/expression_suite.yml"));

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

    const pact_exe = b.addExecutable(.{
        .name = "pact",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/pact_main.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    b.installArtifact(pact_exe);

    const vex_exe = b.addExecutable(.{
        .name = "vex",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/vex_main.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    b.installArtifact(vex_exe);

    const tui_mod = b.createModule(.{
        .root_source_file = b.path("src/lib/tui.zig"),
        .target = target,
        .optimize = optimize,
    });

    const gen_agent_feed = b.addRunArtifact(pact_exe);
    gen_agent_feed.addArgs(&.{ "--emit", "zig", "-o" });
    const agent_feed_zig = gen_agent_feed.addOutputFileArg("agent_feed_gen.zig");
    gen_agent_feed.addFileArg(b.path("../environment/config/nvim/pact/agent_feed.pact"));

    const agent_feed_mod = b.createModule(.{
        .root_source_file = agent_feed_zig,
        .target = target,
        .optimize = optimize,
    });
    agent_feed_mod.addImport("pact_tui", tui_mod);

    const pact_tui_exe = b.addExecutable(.{
        .name = "pact-tui",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/pact_tui_main.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    pact_tui_exe.root_module.addImport("pact_tui", tui_mod);
    pact_tui_exe.root_module.addImport("agent_feed", agent_feed_mod);
    b.installArtifact(pact_tui_exe);

    const pact_tui_test = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/pact_tui_main.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    pact_tui_test.root_module.addImport("pact_tui", tui_mod);
    pact_tui_test.root_module.addImport("agent_feed", agent_feed_mod);
    const pact_tui_test_run = b.addRunArtifact(pact_tui_test);

    const tui_frame_test = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/lib/tui.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    const tui_frame_run = b.addRunArtifact(tui_frame_test);

    const raster_lib = b.addLibrary(.{
        .linkage = .dynamic,
        .name = "tin_raster",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/raster_ffi.zig"),
            .target = target,
            .optimize = if (optimize == .debug) .fast else optimize,
        }),
    });
    b.installArtifact(raster_lib);

    const raster_bitmap_test = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/lib/raster/bitmap.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    const raster_bitmap_run = b.addRunArtifact(raster_bitmap_test);

    const raster_paint_test = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/lib/raster/paint.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    const raster_paint_run = b.addRunArtifact(raster_paint_test);

    const pact_unit_test = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/pact/compiler.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    const pact_unit_run = b.addRunArtifact(pact_unit_test);

    const vex_unit_test = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/vex/compiler.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    const vex_unit_run = b.addRunArtifact(vex_unit_test);
    const vex_step = b.step("test-vex", "Run Vex compiler, fixture and Neovim conformance tests");
    vex_step.dependOn(&vex_unit_run.step);
    const fixtures = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/vex_conformance.zig"),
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
    for ([_][]const u8{ "on", "off" }) |mode| {
        const differential = b.addSystemCommand(&.{ "nvim", "--headless", "-u", "NONE", "-i", "NONE", "-l" });
        differential.addFileArg(b.path("tests/vex_differential.lua"));
        differential.addArtifactArg(vex_exe);
        differential.addArg(mode);
        vex_step.dependOn(&differential.step);

        const lifecycle = b.addSystemCommand(&.{ "nvim", "--headless", "-u", "NONE", "-i", "NONE", "-l" });
        lifecycle.addFileArg(b.path("tests/vex_hosts.lua"));
        lifecycle.addArtifactArg(vex_exe);
        lifecycle.addDirectoryArg(b.path("tests/vex_hosts"));
        lifecycle.addArg(mode);
        vex_step.dependOn(&lifecycle.step);
    }

    const yaml_unit_test = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/lib/yaml.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    const yaml_unit_run = b.addRunArtifact(yaml_unit_test);

    const test_step = b.step("test", "Run the local suite: unit, integration, expressions, architecture, pact, and yaml");
    test_step.dependOn(&unit_run.step);
    test_step.dependOn(&integration_run.step);
    test_step.dependOn(&expression_run.step);
    test_step.dependOn(&b.addRunArtifact(yaml_suite_regression).step);
    test_step.dependOn(&architecture_run.step);
    test_step.dependOn(&pact_unit_run.step);
    test_step.dependOn(&vex_unit_run.step);
    test_step.dependOn(&pact_tui_test_run.step);
    test_step.dependOn(&tui_frame_run.step);
    test_step.dependOn(&raster_bitmap_run.step);
    test_step.dependOn(&raster_paint_run.step);
    test_step.dependOn(&yaml_unit_run.step);

    const unit_step = b.step("test-unit", "Run unit tests only");
    unit_step.dependOn(&unit_run.step);
    unit_step.dependOn(&pact_unit_run.step);
    unit_step.dependOn(&vex_unit_run.step);
    unit_step.dependOn(&pact_tui_test_run.step);
    unit_step.dependOn(&tui_frame_run.step);
    unit_step.dependOn(&raster_bitmap_run.step);
    unit_step.dependOn(&raster_paint_run.step);
    unit_step.dependOn(&yaml_unit_run.step);

    const test_yaml_step = b.step("test-yaml", "Run YAML conformance against an explicit corpus: zig build test-yaml -- <corpus-dir>");
    const yaml_run = b.addRunArtifact(yaml_suite_exe);
    yaml_run.addArtifactArg(test_yaml_exe);
    yaml_run.addPassthruArgs();
    test_yaml_step.dependOn(&yaml_run.step);
}
