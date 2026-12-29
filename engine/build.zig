const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const yaml_mod = b.createModule(.{
        .root_source_file = b.path("src/foundation/lib/yaml.zig"),
    });

    const foundation = b.createModule(.{ .root_source_file = b.path("src/foundation/root.zig"), .target = target, .optimize = optimize });
    yaml_mod.addImport("foundation", foundation);
    const schemalang = b.createModule(.{ .root_source_file = b.path("src/schemalang/root.zig"), .target = target, .optimize = optimize });
    schemalang.addImport("foundation", foundation);
    schemalang.addImport("yaml", yaml_mod);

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
    const install_tin_step = b.step("install-tin", "Install Tin and the editor compiler to the selected prefix");
    install_tin_step.dependOn(&b.addInstallArtifact(exe, .{}).step);

    const run_cmd = b.addRunArtifact(exe);
    run_cmd.step.dependOn(b.getInstallStep());
    run_cmd.addPassthruArgs();

    const test_yaml_exe = b.addExecutable(.{
        .name = "test_yaml_one",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/yaml/test_yaml_one.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    test_yaml_exe.root_module.addImport("yaml", yaml_mod);

    const yaml_suite_exe = b.addExecutable(.{
        .name = "test_yaml_suite",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/yaml/test_yaml_suite.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });

    const yaml_fixture_exe = b.addExecutable(.{
        .name = "test_yaml_fixture",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/yaml/test_yaml_fixture.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });

    const yaml_suite_options = b.addOptions();
    yaml_suite_options.addOptionPath("suite_exe", yaml_suite_exe.getEmittedBin());
    yaml_suite_options.addOptionPath("fixture_exe", yaml_fixture_exe.getEmittedBin());

    const yaml_suite_regression = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/yaml/test_yaml_suite_test.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    yaml_suite_regression.root_module.addOptions("build_options", yaml_suite_options);

    const run_step = b.step("run", "Run tin");
    run_step.dependOn(&run_cmd.step);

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

    const expression_suite_exe = b.addExecutable(.{
        .name = "expression_suite",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/schemalang/expression_suite_main.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    expression_suite_exe.root_module.addImport("yaml", yaml_mod);
    expression_suite_exe.root_module.addImport("foundation", foundation);

    const unit_run = b.addRunArtifact(unit_test);

    const integration_run = b.addSystemCommand(&.{"./tests/tin/test.sh"});
    integration_run.addArtifactArg(exe);

    const expression_run = b.addRunArtifact(expression_suite_exe);
    expression_run.addFileArg(b.path("tests/schemalang/expression_suite.yml"));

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

    const vex_exe = b.addExecutable(.{
        .name = "vex",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/vex/main.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    vex_exe.root_module.addImport("foundation", foundation);
    b.installArtifact(vex_exe);
    install_tin_step.dependOn(&b.addInstallArtifact(vex_exe, .{}).step);

    const tui_frame_test = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/foundation/lib/tui.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    const tui_frame_run = b.addRunArtifact(tui_frame_test);

    const raster_lib = b.addLibrary(.{
        .linkage = .dynamic,
        .name = "tin_raster",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/raster/ffi.zig"),
            .target = target,
            .optimize = if (optimize == .debug) .fast else optimize,
        }),
    });
    raster_lib.root_module.addImport("foundation", foundation);
    b.installArtifact(raster_lib);

    const raster_bitmap_test = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/foundation/lib/raster/bitmap.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    const raster_bitmap_run = b.addRunArtifact(raster_bitmap_test);

    const raster_paint_test = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/foundation/lib/raster/paint.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    const raster_paint_run = b.addRunArtifact(raster_paint_test);

    const vex_unit_test = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/vex/compiler.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    vex_unit_test.root_module.addImport("foundation", foundation);
    const vex_unit_run = b.addRunArtifact(vex_unit_test);
    const vex_hardening_test = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/vex/vex_hardening.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    vex_hardening_test.root_module.addImport("vex", vex_unit_test.root_module);
    const vex_hardening_run = b.addRunArtifact(vex_hardening_test);
    vex_hardening_run.setCwd(b.path("."));
    const vex_step = b.step("test-vex", "Run Vex compiler, fixture and Neovim conformance tests");
    vex_step.dependOn(&vex_unit_run.step);
    vex_step.dependOn(&vex_hardening_run.step);
    const fixtures = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/vex/vex_conformance.zig"),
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
    boot.addFileArg(b.path("tests/vex/vex_boot.lua"));
    boot.addArtifactArg(vex_exe);
    boot.addDirectoryArg(b.path("../environment/config/nvim"));
    boot.addDirectoryArg(b.path("../editor"));
    vex_step.dependOn(&boot.step);
    for ([_][]const u8{ "on", "off" }) |mode| {
        const differential = b.addSystemCommand(&.{ "nvim", "--headless", "-u", "NONE", "-i", "NONE", "-l" });
        differential.addFileArg(b.path("tests/vex/vex_differential.lua"));
        differential.addArtifactArg(vex_exe);
        differential.addArg(mode);
        vex_step.dependOn(&differential.step);

        const lifecycle = b.addSystemCommand(&.{ "nvim", "--headless", "-u", "NONE", "-i", "NONE", "-l" });
        lifecycle.addFileArg(b.path("tests/vex/vex_hosts.lua"));
        lifecycle.addArtifactArg(vex_exe);
        lifecycle.addDirectoryArg(b.path("tests/vex/vex_hosts"));
        lifecycle.addArg(mode);
        vex_step.dependOn(&lifecycle.step);
    }

    const yaml_unit_test = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/foundation/lib/yaml.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    yaml_unit_test.root_module.addImport("foundation", foundation);
    const yaml_unit_run = b.addRunArtifact(yaml_unit_test);

    const test_step = b.step("test", "Run the local suite: unit, integration, expressions, architecture, vex, and yaml");
    test_step.dependOn(&unit_run.step);
    test_step.dependOn(&integration_run.step);
    test_step.dependOn(&expression_run.step);
    test_step.dependOn(&b.addRunArtifact(yaml_suite_regression).step);
    test_step.dependOn(&architecture_run.step);
    test_step.dependOn(&vex_unit_run.step);
    test_step.dependOn(&vex_hardening_run.step);
    test_step.dependOn(&tui_frame_run.step);
    test_step.dependOn(&raster_bitmap_run.step);
    test_step.dependOn(&raster_paint_run.step);
    test_step.dependOn(&yaml_unit_run.step);

    const unit_step = b.step("test-unit", "Run unit tests only");
    for ([_]*std.Build.Module{ foundation, schemalang }) |module| {
        const run = b.addRunArtifact(b.addTest(.{ .root_module = module }));
        unit_step.dependOn(&run.step);
        test_step.dependOn(&run.step);
    }
    unit_step.dependOn(&unit_run.step);
    unit_step.dependOn(&vex_unit_run.step);
    unit_step.dependOn(&vex_hardening_run.step);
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
