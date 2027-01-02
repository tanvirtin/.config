const std = @import("std");
const types_mod = @import("types.zig");

pub const TypeId = types_mod.TypeId;

pub const CompiledIr = struct {
    arena: std.heap.ArenaAllocator,
    module: Module,

    pub fn deinit(self: *CompiledIr) void {
        self.arena.deinit();
    }
};

pub const Module = struct {
    filename: []const u8,
    types: []const types_mod.Type,
    structs: []const types_mod.StructDef,
    enums: []const types_mod.EnumDef,
    opaques: []const types_mod.OpaqueDef,
    externs: []const ExternModule,
    bindings: []const Binding = &.{},
    stores: []const StoreInfo,
    views: []const ViewInfo,
    consts: []const ConstInit,
    functions: []const Function,
    exports: []const ExportEntry,
    tests: []const TestEntry = &.{},
    uses_async: bool = false,
};

pub const TestEntry = struct {
    is_async: bool,
    name: []const u8,
    line: u32,
    func_id: u32,
};

pub const HostKind = enum {
    view,
    statusline,
    popup,
    panel,
};

pub const EditorDeps = struct {
    buffer: bool = false,
    cursor: bool = false,
    diagnostics: bool = false,
    mode: bool = false,
};

pub const ViewTimer = struct {
    name: []const u8,
    is_every: bool,
    delay_func_id: u32,
    when_func_id: ?u32,
    action_func_id: u32,
};

pub const HostConfigVal = struct {
    name: []const u8,
    value: *const Expr,
};

pub const Projection = struct {
    function: Function,
    colors: []const Color,
    handlers: []const Function = &.{},

    pub const Color = struct { fill: []const u8, bold: bool };
};

pub const ViewInfo = struct {
    direct: ?Projection,
    id: u32,
    name: []const u8,
    host_kind: HostKind,
    is_exported: bool,
    host_configs: []const HostConfigVal,
    states: []const StoreState,
    timers: []const ViewTimer,
    render_func_id: u32,
    store_deps: []const StoreDependency,
    editor_deps: EditorDeps,
    has_input: bool,
};

pub const ExternKind = enum {
    lua,
    c_ffi,
};

pub const Binding = struct {
    target: []const u8,
    symbol: []const u8,
};

pub const ExternFn = struct {
    direct: bool = false,
    name: []const u8,
    symbol: []const u8,
    param_types: []const TypeId,
    ret_kind: enum { void_ret, single, fallible_val, fallible_err_only },
    ret_val_ty: ?TypeId,
};

pub const ExternEvent = struct {
    name: []const u8,
    subscribe_fn: []const u8,
    subscribe_args: []const *const Expr,
};

pub const ExternModule = struct {
    id: u32,
    checked: bool,
    kind: ExternKind,
    target: []const u8,
    functions: []const ExternFn,
    events: []const ExternEvent,

    pub fn needsResolver(self: ExternModule) bool {
        if (self.events.len != 0) return true;
        for (self.functions) |function| {
            if (!function.direct) return true;
        }
        return false;
    }
};

pub const EditorEventKind = enum {
    buffer_changed,
    cursor_moved,
    diagnostics_changed,
};

pub const StoreTrigger = union(enum) {
    mount,
    unmount,
    extern_event: struct {
        extern_id: u32,
        event_idx: u32,
    },
    editor_event: EditorEventKind,
};

pub const StoreDependency = struct {
    name: []const u8,
    mask: u32,
};

pub const StoreState = struct {
    mask: u32 = 0,
    name: []const u8,
    line: u32,
    init: *const Expr,
};

pub const AsyncDerive = struct {
    source: []const u8,
    capacity: u32,
    debounce: u32,
    keep_previous: bool,
};

pub const StoreDerive = struct {
    async_spec: ?AsyncDerive = null,
    read_mask: u32,
    name: []const u8,
    line: u32,
    func_id: u32,
};

pub const StoreHandler = struct {
    func_id: u32,
    triggers: []const StoreTrigger,
};

pub const StoreAction = struct {
    status: ?struct { field: []const u8, policy: []const u8, mask: u32 } = null,
    can_throw: bool,
    write_mask: u32,
    name: []const u8,
    func_id: u32,
};

pub const StoreInvariant = struct {
    label: []const u8,
    loc: []const u8,
    func_id: u32,
};

pub const StoreInfo = struct {
    keyed: bool = false,
    id: u32,
    name: []const u8,
    is_exported: bool,
    states: []const StoreState,
    derives: []const StoreDerive, // topologically sorted
    handlers: []const StoreHandler,
    actions: []const StoreAction,
    invariants: []const StoreInvariant = &.{},
};

pub const EditorReadKind = enum {
    buffer,
    cursor,
    diagnostics,
    mode,
};

pub const EditorActionKind = enum {
    jump,
    open,
    close,
};

pub const ConstInit = struct {
    name: []const u8,
    line: u32,
    value: *const Expr,
};

pub const ExportEntry = struct {
    name: []const u8,
    kind: enum { func, constant, store, view },
    func_id: u32,
};

pub const LocalInfo = struct {
    id: u32,
    name: []const u8,
    is_const: bool,
    is_captured: bool,
};

pub const UpvalueInfo = struct {
    is_local: bool,
    index: u32,
    is_immutable: bool,
    name: []const u8,
};

pub const Function = struct {
    id: u32,
    name: []const u8,
    line: u32,
    end_line: u32,
    param_count: u8,
    locals: []const LocalInfo,
    upvalues: []const UpvalueInfo,
    uses_module: bool,
    is_top_level: bool,
    ret_is_fallible: bool,
    ret_has_value: bool,
    body: []const Stmt,
};

pub const BuiltinKind = enum {
    concat,
    format,
    div,
    len,
    byte_len,
    lower,
    upper,
    contains,
    make_error,
    list_pop,
    list_slice,
    tostring,
};

pub const UnaryOp = enum {
    neg,
    not,
};

pub const BinaryOp = enum {
    or_op,
    and_op,
    eq,
    ne,
    lt,
    le,
    gt,
    ge,
    add,
    sub,
    mul,
    div,
    mod,
};

pub const FieldVal = struct {
    name: []const u8,
    value: *const Expr,
};

pub const MatchArm = struct {
    cond: ?*const Expr, // null => default / wildcard arm
    binds: []const Stmt,
    guard: ?*const Expr = null,
    body: *const Expr,
};

pub const Stmt = struct {
    line: u32,
    kind: Kind,

    pub const Kind = union(enum) {
        let_local: struct {
            local_id: u32,
            value: *const Expr,
        },
        let_pair: struct {
            val_local: ?u32,
            err_local: ?u32,
            call: *const Expr,
        },
        set_local: struct {
            local_id: u32,
            value: *const Expr,
        },
        set_upval: struct {
            upval_idx: u32,
            value: *const Expr,
        },
        set_field: struct {
            object: *const Expr,
            field: []const u8,
            value: *const Expr,
        },
        set_list_idx: struct {
            list: *const Expr,
            index: *const Expr,
            value: *const Expr,
        },
        set_map_idx: struct {
            map: *const Expr,
            key: *const Expr,
            value: *const Expr,
            key_is_number: bool,
        },
        list_push: struct {
            list: *const Expr,
            value: *const Expr,
        },
        store_set: struct {
            store_name: []const u8,
            field: []const u8,
            value: *const Expr,
        },
        view_state_set: struct {
            state_obj: *const Expr,
            field: []const u8,
            value: *const Expr,
        },
        expr_stmt: *const Expr,
        return_void,
        return_one: *const Expr,
        return_pair: struct {
            first: *const Expr,
            second: *const Expr,
        },
        if_stmt: struct {
            cond: *const Expr,
            then_stmts: []const Stmt,
            else_stmts: []const Stmt,
        },
        while_stmt: struct {
            close_from_local: ?u32,
            cond: *const Expr,
            body: []const Stmt,
        },
        for_range: struct {
            idx_local: u32,
            start: *const Expr,
            end_val: *const Expr,
            inclusive: bool,
            close_from_local: ?u32,
            body: []const Stmt,
        },
        for_list: struct {
            idx_local: ?u32,
            item_local: u32,
            locals_end: u32,
            list: *const Expr,
            close_from_local: ?u32,
            body: []const Stmt,
        },
        for_map: struct {
            key_local: u32,
            val_local: u32,
            map: *const Expr,
            close_from_local: ?u32,
            body: []const Stmt,
        },
        break_stmt: struct {
            close_from_local: ?u32,
        },
        continue_stmt: struct {
            close_from_local: ?u32,
        },
        block: struct {
            stmts: []const Stmt,
            close_from_local: ?u32,
        },
    };
};

pub const AsyncOpKind = enum {
    submit_action,
    reset_action,
    spawn_task,
    spawn_pair_task,
    await_val,
    await_pair,
    push_cancel,
    pop_cancel,
    cancel_task,
    run_sync,
    yield_now,
    sleep_ms,
};

pub const Expr = struct {
    line: u32,
    ty: TypeId,
    kind: Kind,

    pub const Kind = union(enum) {
        number: f64,
        string: []const u8,
        bool_lit: bool,
        none_lit,
        local: u32,
        upval: u32,
        module_get: []const u8,
        unary: struct {
            op: UnaryOp,
            operand: *const Expr,
        },
        binary: struct {
            op: BinaryOp,
            lhs: *const Expr,
            rhs: *const Expr,
        },
        struct_eq: struct {
            lhs: *const Expr,
            rhs: *const Expr,
            struct_idx: u32,
            negate: bool,
        },
        enum_eq: struct {
            lhs: *const Expr,
            rhs: *const Expr,
            enum_idx: u32,
            negate: bool,
        },
        coalesce: struct {
            lhs: *const Expr,
            rhs: *const Expr,
        },
        try_expr: struct {
            call: *const Expr,
            defers: []const Stmt,
            ret_has_value: bool,
        },
        try_catch: struct {
            thunk_func_id: u32,
            err_local: ?u32,
            catch_stmts: []const Stmt,
            catch_val: *const Expr,
        },
        call: struct {
            callee: *const Expr,
            args: []const *const Expr,
            ret_count: u8,
        },
        extern_call: struct {
            extern_id: u32,
            fn_idx: u32,
            args: []const *const Expr,
            ret_count: u8,
            check_boundary: bool,
            is_async: bool = false,
            binding: ?u8 = null,
        },
        extern_method_call: struct {
            receiver: *const Expr,
            symbol: []const u8,
            args: []const *const Expr,
            ret_count: u8,
        },
        store_get: struct {
            store_name: []const u8,
            field: []const u8,
        },
        store_action_call: struct {
            store_name: []const u8,
            action: []const u8,
            args: []const *const Expr,
            ret_count: u8,
        },
        editor_read: EditorReadKind,
        editor_action: struct {
            kind: EditorActionKind,
            args: []const *const Expr,
        },
        async_op: struct {
            op: AsyncOpKind,
            args: []const *const Expr,
            ret_count: u8 = 1,
        },
        view_call: struct {
            view_name: []const u8,
            props: []const FieldVal,
        },
        builtin_call: struct {
            builtin: BuiltinKind,
            args: []const *const Expr,
        },
        field_get: struct {
            object: *const Expr,
            field: []const u8,
        },
        list_get_checked: struct {
            list: *const Expr,
            index: *const Expr,
        },
        list_get_opt: struct {
            list: *const Expr,
            index: *const Expr,
        },
        list_len: *const Expr,
        map_get: struct {
            map: *const Expr,
            key: *const Expr,
        },
        list_lit: []const *const Expr,
        map_lit: struct {
            keys: []const *const Expr,
            vals: []const *const Expr,
            key_is_number: bool,
        },
        struct_lit: []const FieldVal,
        tagged_variant: struct {
            tag: i32,
            fields: []const FieldVal,
        },
        tagged_is: struct {
            value: *const Expr,
            tag: i32,
        },
        closure: u32, // func_id
        block_expr: struct {
            stmts: []const Stmt,
            result: *const Expr,
        },
        if_expr: struct {
            cond: *const Expr,
            then_stmts: []const Stmt,
            then_val: *const Expr,
            else_stmts: []const Stmt,
            else_val: *const Expr,
        },
        match_expr: struct {
            scrutinee_local: u32,
            scrutinee: *const Expr,
            arms: []const MatchArm,
        },
    };
};
