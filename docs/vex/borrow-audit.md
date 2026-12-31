# Borrow checker audit for Draft 00

**Recommendation.** Start with a narrow lifetime check for owned classes,
captured borrows and destruction. Keep ordinary data mutation under the
[value rules](values.md). A rule snapshot must stay unchanged even when no
class borrow exists. A borrow checker alone cannot make a shared Lua table
behave like an independent value.

Three native DeepSeek reviewers traced pinned source excerpts and test cases.
The coordinator checked the cited code and added the Polonius comparison.
This is a source review. No upstream suite was run and no implementation is
certified sound. Links pin each revision and serve as the reproduction index.

## Rust — which storage conflicts?

The [MIR checker](https://rustc-dev-guide.rust-lang.org/borrow-check.html)
separates two questions. [Dataflow](https://github.com/rust-lang/rust/blob/16c1e12ad7d2c99998ff054021b22fd862b4ec96/compiler/rustc_borrowck/src/dataflow.rs#L160-L208)
determines where loans go out of scope. A [projection comparison](https://github.com/rust-lang/rust/blob/16c1e12ad7d2c99998ff054021b22fd862b4ec96/compiler/rustc_borrowck/src/places_conflict.rs#L338-L355)
distinguishes fields of an ordinary struct. With [unknown indices](https://github.com/rust-lang/rust/blob/16c1e12ad7d2c99998ff054021b22fd862b4ec96/compiler/rustc_borrowck/src/places_conflict.rs#L390-L413)
the caller chooses which conservative assumption its analysis needs.

Compare the same named test in two fixtures. After moving field b, Rust
[accepts borrowing a](https://github.com/rust-lang/rust/blob/16c1e12ad7d2c99998ff054021b22fd862b4ec96/tests/ui/borrowck/borrowck-field-sensitivity-rpass.rs#L57-L62)
and [rejects borrowing b](https://github.com/rust-lang/rust/blob/16c1e12ad7d2c99998ff054021b22fd862b4ec96/tests/ui/borrowck/borrowck-field-sensitivity.rs#L17-L22).
This isolates the path from the enclosing variable.

For Vex, record root plus projections and source spans. Treat two dynamic
indices as potentially overlapping for safety. Distinct fields containing
references can still point to one client. Follow the referent when checking
destruction. Do not infer distinct clients from distinct field names.

## Hylo — where does the borrow end?

Hylo [selects access effects](https://github.com/hylo-lang/hylo/blob/2b7acb126e2fd46d68289ac4fa3e0faf79b90445/Sources/IR/Analysis/Module+AccessReification.swift#L39-L75),
[extends live ranges through derived accesses and captures](https://github.com/hylo-lang/hylo/blob/2b7acb126e2fd46d68289ac4fa3e0faf79b90445/Sources/IR/Analysis/Module+CloseBorrows.swift#L100-L126)
and [restores the prior borrower at the end of a reborrow](https://github.com/hylo-lang/hylo/blob/2b7acb126e2fd46d68289ac4fa3e0faf79b90445/Sources/IR/Analysis/Module+Ownership.swift#L185-L207).
The capture path here assumes stack storage and has an unimplemented case.
It cannot establish safety for an arbitrary editor callback.

[LocalInout](https://github.com/hylo-lang/hylo/blob/2b7acb126e2fd46d68289ac4fa3e0faf79b90445/Tests/EndToEndTests/TestCases/LocalInout.hylo#L16-L26)
mutates a local and then a projected property in succession.
[IllegalMutation](https://github.com/hylo-lang/hylo/blob/2b7acb126e2fd46d68289ac4fa3e0faf79b90445/Tests/HyloTests/TestCases/Lowering/IllegalMutation.hylo#L1-L11)
expects a diagnostic on mutable access through an immutable parameter.

For Vex, mark implicit uses from deferred calls, closure captures and
destructors. A panel may have no further explicit reads while its queued
callback still borrows the client. End a synchronous borrow at its proven
last use. Require an explicit registration lifetime for a retained callback.

## Move — what depends on a reference?

Move checks reference safety on bytecode. Its [borrow graph](https://github.com/move-language/move/blob/c453c90994cba0af30314fe4134acee57fb20d0c/language/move-borrow-graph/src/graph.rs#L176-L207)
can route existing paths through a newly added intermediate reference.
The verifier [checks writability](https://github.com/move-language/move/blob/c453c90994cba0af30314fe4134acee57fb20d0c/language/move-bytecode-verifier/src/reference_safety/abstract_state.rs#L241-L247)
before [accepting a write](https://github.com/move-language/move/blob/c453c90994cba0af30314fe4134acee57fb20d0c/language/move-bytecode-verifier/src/reference_safety/abstract_state.rs#L405-L413).

In [the fixture](https://github.com/move-language/move/blob/c453c90994cba0af30314fe4134acee57fb20d0c/language/move-bytecode-verifier/transactional-tests/tests/reference_safety/assign_field_after_local.mvir#L10-L21),
the parameter is a mutable reference. Copying that reference and borrowing
a field leaves a live dependency when the parent is overwritten. The
[expected rejection](https://github.com/move-language/move/blob/c453c90994cba0af30314fe4134acee57fb20d0c/language/move-bytecode-verifier/transactional-tests/tests/reference_safety/assign_field_after_local.exp#L3-L9)
is a useful negative case for owner invalidation. It says nothing about
copying a Vex data value.

For Vex, track dependencies through borrowed fields and captures. Verify
the lowered representation preserves required release edges. Defer a full
graph implementation until a smaller checker fails a concrete example.

## Polonius — how do we check the checker?

Compare its [naive rules](https://github.com/rust-lang/polonius/blob/bfd4c945b7713d0e66a3cde80475d9a4494740df/polonius-engine/src/output/naive.rs#L210-L224) and
[optimized rules](https://github.com/rust-lang/polonius/blob/bfd4c945b7713d0e66a3cde80475d9a4494740df/polonius-engine/src/output/datafrog_opt.rs#L368-L401) for detecting invalidation
of a live loan. Use this as an engineering pattern. Keep a straightforward
reference analysis and compare its rejected accesses with an optimized pass
on the same control-flow graphs. Two emitters sharing one analysis will
both miss the same checker bug. Include hand-labeled fixtures as well.

## Proposed Vex experiment

1. After type checking, expose a control-flow graph with creation, projection,
   capture, use, invalidation, suspension and cleanup sites. Preserve spans
   for the owner, borrow and conflicting operation. Model early returns and
   failure exits before computing liveness.
2. For each reachable path ask whether a use could follow destruction.
   At a branch merge retain possible invalidations from either predecessor.
   Iterate loop back edges to stability. Reject a possible invalid use with
   a witness path. Include hidden uses in cleanup.
3. Start with scoped borrows and known synchronous calls. Reject escape to
   an unknown retaining extern. The host must support revocation and release
   of captures before a queued registration can borrow an owner safely.
4. Check the same facts before either backend emits code. Independently test
   the emitted cleanup order, host detachments and late callbacks on both.
   LuaJIT GC reclaims unreachable memory. It cannot revoke host permissions.

| Paired fixture | Expected distinction |
| --- | --- |
| Edit a copied rule versus copy a client reference | Original rule stays unchanged. Both references still identify one client. |
| Close both panels before the client versus destroy the client with a pending panel cleanup | Accept the first. Diagnose the second at destruction and cite the deferred use. |
| Conditional destruction followed by a read versus return on the destroyed branch | Reject the reachable invalid use. Accept the disjoint continuation. |
| Inline callback versus retained callback capturing a scoped client | Accept synchronous use. Reject unbounded escape at the capture site. |
| Old completion after a new search versus current completion | Both may be well typed. The runtime must reject stale publication. |

The [aliasing issue](issues.md#vex-004--mutable-local-can-change-immutable-parameter)
and [queued timer](ownership.md#04timer--revocation-reaches-queued-work)
are the first local witnesses. Resolve whether Vex permits implicit ownership
transfer on return before designing syntax for moves. No native backend,
new borrow syntax or general exclusive-reference system is required to
evaluate these cases.
