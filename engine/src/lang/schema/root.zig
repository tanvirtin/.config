pub const bootstrap = @import("bootstrap.zig");
pub const compile_core = @import("compile_core.zig");
pub const core = @import("core.zig");
pub const diagnostic = @import("diagnostic.zig");
pub const dogfood_test = @import("dogfood_test.zig");
pub const engine = @import("engine.zig");
pub const expression = @import("sublang/expression/mod.zig");
pub const ir = @import("ir.zig");
pub const resolve = @import("resolve.zig");

test {
    _ = bootstrap;
    _ = compile_core;
    _ = core;
    _ = diagnostic;
    _ = dogfood_test;
    _ = engine;
    _ = expression;
    _ = ir;
    _ = resolve;
}
pub const recipe_schema = @embedFile("schemas/recipe.yaml");
