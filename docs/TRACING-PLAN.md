# A CPU tracer for the Gambatte core: plan

Status: M1 (registers and cycles), M2 (the trace), the M3 gate legs, the
M4 documents, M5 (mnemonics), M6a (address-hit breakpoints and
watchpoints), M6b (values and replacement, as
patches/0001-memory-callback-value) and GetMemoryCallbackPc are done
on the local branch
`feature/cpu-trace`, with the harness options they need. The M4 frontend
window leg runs under CSX (1.8.1+: its Lua trace library opens the Trace
Logger and logs to a file) and is a SKIP under the Qt window, whose Lua
has no trace library and whose tool list excludes core windows (issue
610). This page says what a fork of this core would add, why each piece
is shaped the way it is, what proves it, and what is the owner's to
decide.

## What is asked

A fork of chimera-core-gambatte that lets a person debug a Game Boy or Game Boy
Color program from inside Chimera: see every instruction the CPU executes, with
the registers beside it, and watch the machine's state change. Chimera already
has the tools. What it does not have is a core that feeds them; this core
exports memory, but no registers and no trace. Address-hit breakpoints and
watchpoints are a second, optional surface (M6); the first cut is registers and
the trace.

The work is therefore in this repository's adapter (`waterbox/cinterface.cpp`)
and in its tests. Nothing in Chimera changes, and nothing in libgambatte
changes.

## The checkout this was written against

Built and tested on 2026-12-09, before any tracing code:

- `chimera-core-gambatte` main at `161aa18` (nightly-2026-11-28), gambatte-core
  at `5a41a68c`.
- WSL2 Ubuntu 24.04, gcc 13.3.0: the native reference in
  `build/meson-native`, the sandboxed core in `build/meson-guest/core.wbx`,
  and the package `gambatte.chimeraCore` installed in
  `C:\chimera-csx\build\Cores` (sha1 `c2d9a221c318742eda569a75395c608b8ceefe62`,
  version `161aa18f229c+local`, upstream pin `5a41a68c`, 39 entries,
  `kit.savedata` window).
- The gate: 43 passed, 0 failed, 9 skipped. Upstream's hardware tests gave
  GB 1740/1740, GBC 3154/3154, GBA 3080/3154, failing exactly the 74 Game Boy
  Advance tests upstream's own runner fails. The sandbox sample of one test in
  25 agreed with the native build. The 9 skips are the boot ROMs and games
  this machine does not have.

## What the frontend already provides

Chimera's engine probes a core after `Init` for optional tooling: four
independent groups (surfaces, registers, buses and trace) plus a few single
exports, and it offers the matching tool only when the exports are present
(`source/engine/include/chimera/engine.h`, `source/engine/source/session.cpp`).
The names are fixed. Buses are already exported by this core; the rest that
matter here:

| Group | Exports | Tool |
|---|---|---|
| registers | `GetRegisterCount`, `GetRegisterName`, `GetRegisterBits`, `GetRegisterValue`, optional `SetRegisterValue` | CPU Registers panel of the Generic Debugger |
| trace | `TraceSetEnabled`, `TraceGetLineCount`, `TraceGetBuffer`; optional `TraceGetUsedBytes`, `TraceGetOverflow`, `TraceClear`, `TraceGetHeader` | Trace Logger |
| memory callbacks (separate from the four groups) | `GetMemoryCallbackScopes`, `SetMemoryCallback`, `AddMemoryWatch`, `RemoveMemoryWatch`, optional `GetMemoryCallbackReplaceable` | breakpoints and watchpoints |
| cycles | `GetExecutedCycles` | `emu.totalexecutedcycles()` and the debugger's status |

How the trace works, which decides the design:

- The guest appends NUL-terminated lines to a buffer of its own. The engine
  drains it **once per frame**: one crossing per frame, not one per
  instruction.
- A tab in a line splits it into the Trace Logger's two columns: what executed
  on the left, the machine state on the right. A line without a tab is one
  wide column.
- `TraceGetHeader` is a short description of what the lines contain. CSX shows
  it in the Trace Logger's status line; the Qt window shows it as a property.
- Attaching a sink turns tracing on. The engine remembers that wish and, after
  every savestate or greenzone load, turns tracing back on and asks the core to
  clear its buffer. The buffer is not part of a state, so it must live in
  invisible memory.
- `TraceSetEnabled(0)` must stop the work in the guest, not just hide the
  window; the engine calls it when the window closes.
- Registers are probed once after `Init`, so how many there are and what they
  are called may depend on the machine (a link machine has more than one CPU),
  but they must not change while the session runs.
- `SetRegisterValue` is called as a void function: the engine and miniBox's
  `kit.registers` window decide from its presence whether registers can be
  written at all, and a core that cannot write them simply does not export
  it. (An early draft of this plan had it return 0 or 1; the engine as built
  casts it to `void (*)(int32_t, int64_t)` and ignores any return value.)

Chimera CSX, the WinForms fork this machine runs, wires the same engine calls
to `ITraceable` and its own Trace Logger
(`Chimera.Emulation.Common/Waterbox/WaterboxCore.Tooling.cs`,
`Chimera.Client.GUI/tools/TraceLogger.cs`). Upstream Chimera (the Qt window)
shows a core's tools as package windows; miniBox's `waterbox_windows.h`
provides ready-made `kit.registers` and `kit.trace` windows built on exactly
these exports, and `windows/add-windows.py` adds them to a package
automatically when `core.wbx` has the exports. One core therefore serves both
frontends, and `waterbox.config` needs no window declaration written by hand.

A real precedent is in `ToolAssisted-run/chimera-core-quickernes`
(`waterbox/waterbox.cpp`): a 1 MiB invisible ring buffer, one `snprintf` per
instruction, `TraceSetEnabled` installing the emulator's trace callback, and
registers from the emulator's own `get_regs`. This plan follows that shape.

## What libgambatte already provides

The pinned gambatte-core commit (`5a41a68c`, 2026-11-28 nightly) already has
everything the emulator side needs. No patch is required, so `patches/` stays
empty and the pin can move later without rebasing a patch.

- `GB::setTraceCallback(void (*)(void *))` (`libgambatte/include/gambatte.h`).
  The callback receives `unsigned result[14]`:
  `[0]` cycle offset, `[1]` PC, `[2]` SP, `[3]` A, `[4]` B, `[5]` C, `[6]` D,
  `[7]` E, `[8]` F, `[9]` H, `[10]` L, `[11]` prefetched flag,
  `[12]` opcode and its two operand bytes, `[13]` the LCD's current line
  (`FF44`). `[1]` to `[11]` and `[13]` are the state **before** the
  instruction; `[12]` is that instruction.
- Installing a callback switches `CPU::runFor` to its `process<true>` path.
  That path exists upstream for this purpose, but it must still be proved not
  to change the machine: see the determinism leg below.
- `GB::getRegs(int *dest)` / `GB::setRegs(int *src)`: PC, SP, A, B, C, D, E,
  F, H, L.
- `GB::timeNow()`: the machine's cycle-based counter in dividers (2^21 a
  second). The CPU clock is 4,194,304 Hz, so CPU cycles are `timeNow() * 2`.
- `setReadCallback`, `setWriteCallback`, `setExecCallback`: the basis for the
  optional breakpoint phase.

The callback has no context pointer, so a link machine cannot tell from the
arguments which Game Boy called. Each Game Boy is a separate `gambatte::GB`,
so each gets its own callback function (four small functions, or one template
instantiated four times), each writing its own prefix.

## Design

### One file, one section

`waterbox/cinterface.cpp` gains a "tools" section beside the memory exports it
already has. `meson.build` does not change: the same file is compiled into the
native reference and into the guest, and `ECL_EXPORT` works in both.

The native reference is not an afterthought: `run-native` includes the same
`cinterface.cpp`, so the gate can drive the exports in-process and compare the
native answer with the sandboxed one.

### Trace buffer

```c++
enum { kTraceBytes = 8 << 20 };
ECL_INVISIBLE static char g_trace[kTraceBytes];
static int g_traceUsed, g_traceLines, g_traceEnabled, g_traceOverflow;
```

- A static `ECL_INVISIBLE` array is in the guest's `.ldata.invis` section: it is
  marked invisible by the loader, is in no savestate, and is not the `invis`
  arena the layout sizes. The package stays small because zero pages compress.
- 8 MiB, not quickerNES's 1 MiB: a Game Boy executes about 1.05 million
  instructions a second (4,194,304 Hz at roughly four cycles an instruction),
  about 17,600 lines a frame, about 1.2 MiB a frame at 67 bytes a line. A
  four-Game-Boy link machine produces about 4.7 MiB a frame. The host drains
  once a frame, so 8 MiB covers the worst case with room for a frame that
  overruns.
- `TraceSetEnabled(0)` removes the callback and clears the counters and the
  buffer. `TraceClear` clears them without changing the enabled flag.
- On overflow: stop appending, set the overflow flag, keep what is there. The
  flag is reported once by the frontend and cleared by `TraceClear`.
- The buffer address is stable for the session, which is what
  `TraceGetBuffer` promises.

### Line format

One tab, so the two-column Trace Logger works:

```
P1 PC:0150 OP:3E 41\tAF:01B0 BC:0013 DE:00D8 HL:014D SP:FFFE LY:90
```

- `PC`, `OP` on the left; the register state on the right.
- `OP` is the opcode followed by its operand bytes, so the reader can see
  `LD A,$41` without a disassembler. A 256-entry length table gives how many
  operand bytes follow; it is also the first piece of M5's decoder.
- `LY` is the LCD line, which is what a Game Boy programmer watches when a
  write lands at the wrong moment in the frame.
- On a link machine the line starts `P1 ` to `P4 `; on a single console there
  is no prefix, matching how memory domains are named ("WRAM" versus "P2
  WRAM"). The header says so.

Header: `Game Boy: PC, opcode | AF, BC, DE, HL, SP, LY`.

Estimated cost: `snprintf` at about 1 million calls a second per Game Boy is
the dominant cost of tracing. Measure it (see the test plan); if a frame takes
more than about twice as long with tracing on, replace `snprintf` with a small
fixed-width hexadecimal writer. That is a local change in the same file and
does not alter the format.

### Registers

Ten per Game Boy, in this order, which is the order the debugger expects to
read them and the order `getRegs` returns them in spirit:

| Name | Bits |
|---|---|
| A, F, B, C, D, E, H, L | 8 |
| SP, PC | 16 |

- `GetRegisterValue` reads all ten with `getRegs` and returns the asked one.
- `SetRegisterValue` reads all ten, replaces one, and calls `setRegs`. Writing
  `F` therefore recomputes the flags exactly as the CPU does; the low nibble is
  ignored by `setRegs`.
- On a link machine, each machine's ten are named `P1 A` ... `P4 PC`, so one
  register box serves the whole machine. `GetExecutedCycles` reports the first
  Game Boy's `timeNow() * 2`; the Game Boys are stepped within four samples of
  each other, and a single number has to be defined, so the one that owns the
  frame timeline is used.
- An alternative is six 16-bit pairs (AF, BC, DE, HL, SP, PC), which halves the
  link list. It loses the ability to edit F on its own and does not match what
  Game Boy debuggers usually show. This plan keeps the ten 8/16-bit registers.

### Memory callbacks (breakpoints and watchpoints)

A second, independent surface. The engine probes it separately after `Init`
and offers breakpoints only when all four required exports answer. The exact
contract, read from `session.cpp`:

| Export | Signature | Meaning |
|---|---|---|
| `GetMemoryCallbackScopes` | `const char *(void)` | Newline-separated scope names, the main one first. Empty means this core watches no memory. |
| `SetMemoryCallback` | `void(uint64_t fn)` | The engine hands over the guest address of callback slot 4. Store it in `ECL_INVISIBLE`; it is the same address in every session and must be in no savestate. |
| `AddMemoryWatch` | `int32_t(int32_t kind, int32_t scope, uint64_t address)` | 1 accepted, 0 refused (unknown kind or scope, or the table is full). `CE_ANY_ADDRESS` (all ones) means every address of that scope. |
| `RemoveMemoryWatch` | `void(int32_t kind, int32_t scope, uint64_t address)` | Removes one watch, or the any-address watch. |
| `GetMemoryCallbackReplaceable` | `int32_t(void)` | Optional. Bit `1 << kind` for each kind whose value the core lets the caller rewrite. This core returns 0. |

Kinds: 0 execute, 1 read, 2 write. A scope is an index into the names above;
for a link machine there is one scope per Game Boy, named `P1 System Bus` to
`P4 System Bus`, so a breakpoint can belong to one console.

When a watched access happens, inside `FrameAdvance`, the core calls the slot's
address as an ordinary function:

```c++
typedef uintptr_t (*MemCall)(uintptr_t kind, uintptr_t scope, uintptr_t address,
                             uintptr_t value, uintptr_t size, uintptr_t replacement);
((MemCall)g_memCallback)(kind, scope, address, value, size, 0);
```

All six arguments are `uintptr_t`; miniBox traps the call and runs the engine's
`memoryDispatch`, which records the work and forwards the six values. The return
value is ignored. `replacement` is a guest pointer to a `uint64_t` a replaceable
core offers; it is 0 here, and `GetMemoryCallbackReplaceable` says why.

What the six values can honestly be without changing libgambatte:

- **execute**: `address` is the instruction's first byte, `value` 0, `size` 1.
  `setExecCallback` fires before the opcode fetch, which is exactly a breakpoint.
- **read**: Gambatte's read callback gives the address only, before the read:
  `value` 0, `size` 1. `setReadCallback` deliberately does not see opcode
  first-byte fetches, so an execute watch covers those and a read watch does not.
- **write**: the callback fires before the write and is given no value:
  `value` 0, `size` 1. Reading the bus from inside the callback would give the
  old byte and could re-enter a mapper, so it is not done.

These are **address hits**. A breakpoint and an address-only watchpoint work;
a script that asks for the value being written gets 0, and the documentation
must say so rather than pretend. Exact values need a patch to the upstream
callback (M6b).

Installation and storage:

- The watch table and the callback address live in `ECL_INVISIBLE`. The engine
  promises watches survive savestate loads, and invisible memory is neither
  saved nor restored, so that holds and a state costs nothing for the table.
- Capacity: 64 addresses per kind per scope, four scopes, a flat array and a
  linear scan, plus one any-address flag per kind per scope. A full table
  refuses with 0 instead of silently dropping a watch; the frontend then tells
  the person which breakpoint it could not set.
- The three upstream callbacks are installed only for kinds that have a watch,
  and cleared when the last watch of that kind is removed. A session with no
  breakpoints therefore never takes the `slowCallbacksActive()` path.
- `AddMemoryWatch` and `RemoveMemoryWatch` are called between frames; the next
  frame uses the new table, and no callback is installed half way through a
  frame.
- The upstream callbacks have no context pointer, so like the trace there is
  one small function per kind per Game Boy, each knowing its scope index.

Cost:

- A hit is one guest-to-host call. Watching a hot address (a per-frame counter)
  is visible in the frame time; measure it.
- `CE_ANY_ADDRESS` on execute is one crossing per instruction, about a million
  a second. The engine offers it and the core accepts it, but the Trace Logger
  with its per-frame drain is the cheaper way to see every instruction. The
  same warning applies to a read or write watch over the whole bus.
- A hit pauses nothing. The waterbox ABI cannot stop mid-frame, so the
  frontend receives the hit during the frame and decides at the frame boundary
  what to show. Stepping is still not available.

### What does not change

- Emulation: neither callback changes what the machine computes; the trace
  callback reads CPU state and appends bytes, and a memory callback reports an
  address and returns. The one thing that does change is which `process`
  template is instantiated (`slowCallbacksActive()` with watches), and the
  determinism legs exist to prove the two produce the same machine.
- Savestates: the trace buffer, the counters, the watch table and the callback
  address are invisible; the trace callback pointer is not in `SYNCFUNC(CPU)`,
  so states stay portable. The engine re-enables tracing and clears the buffer
  after a load, and the watch table survives it.
- The package format, the settings, the movie format and the file slots. No
  new setting is needed: the Trace Logger's own start and stop are the switch.
- The licence: MIT adapter, GPL-2 libgambatte, unchanged.

## Milestones

Estimates assume one person who already knows this repository.

### M0 - the fork (half a day)

Create `CloakTheLurker/chimera-core-gambatte` as a fork of
`ToolAssisted-run/chimera-core-gambatte` (a repository is the owner's to
create). In the local checkout: `origin` is the fork, `upstream` is
ToolAssisted-run, branch `main` tracks both. Work on a branch, `feature/cpu-trace`,
so a pull request upstream stays possible and `main` stays a clean mirror.

Proof: `git fetch upstream`, `git merge-base --is-ancestor upstream/main main`,
and a build from a fresh clone of the fork.

### M1 - registers and cycles (one day)

The ten exports, the link naming, `SetRegisterValue`, `GetExecutedCycles`.
No trace yet.

Proof: the register legs below, native and sandbox; a read of a known point in
the test program; a write of PC that changes where the program goes.

### M2 - the trace (two to three days)

The buffer, the four callbacks, the formatter, the seven exports, the link
prefixes. The `run-native`/`run-wbx` harness gains `--trace-out <file>` and
`--trace-frames <n>` so the gate can drain every frame exactly as the engine
does.

Proof: the trace legs below, native against sandbox byte for byte, plus a
frame-time measurement with tracing on and off.

### M3 - the gate (two days)

Every leg in the test plan, each one seen to fail once by breaking the thing
it covers.

### M4 - documents and package (half a day)

`docs/BUILDING.md` gains the two harness options; `docs/PLAN.md` gains a dated
section with the decisions and the measurements; `AGENTS.md` gains a line
under "Layout" for the tools section; `README.md` gains one sentence under RAM
Watch and RAM Search saying the trace and registers are there. The package's
`waterbox.config` is untouched: `add-windows.py` adds `kit.registers` and
`kit.trace` by itself.

Proof: the contract tests on the package, and the frontend legs on Windows and
Linux.

### M5 - optional: mnemonics (one to two days)

Decode the opcode to `LD A,$41` in the left column. A 256-entry SM83 table
plus the CB page, pure data and a small function, no emulation. This is what
turns the trace from a hex dump into something a person reads.

### M6 - optional: breakpoints and watchpoints (three to five days)

Builds the memory-callback surface described under Design. Nothing here is
needed for M1 to M4 and it must not hold them up.

**M6a, no upstream change (three to five days).**

- `GetMemoryCallbackScopes` with one scope per Game Boy.
- `SetMemoryCallback`, storing the slot-4 address in `ECL_INVISIBLE`.
- `AddMemoryWatch` and `RemoveMemoryWatch` over the invisible table, with
  `CE_ANY_ADDRESS` handled by the per-kind flag and a full table refused.
- The three upstream callbacks, one set per Game Boy, installed only for the
  kinds that have a watch. Values and widths as described: address hits with
  `value` 0 and `size` 1, and `GetMemoryCallbackReplaceable` returning 0.
- The harness becomes a small engine for this: `--watch KIND:SCOPE:ADDRESS`
  adds a watch and counts hits, printed at the end. `run-native` passes the
  address of its own dispatch function; `run-wbx` asks miniBox for a
  guest-callable address with `wbx_get_callback_addr` on slot 4, as the engine
  does, and passes that. Both dispatches print the same line, so native and
  sandbox are compared like everything else.
- The seven gate legs under "Test plan".

**M6b, only if value hits are required (one to two days plus a rebase cost).**
A numbered patch to gambatte-core that widens `MemoryCallback` to carry the
value and width of a read or write, and the plumbing in `memory.cpp` to pass
them. That turns an address hit into a real watchpoint and makes
`event.onmemorywrite` give the value. It changes the pinned tree, so every
future pin move needs the patch rebased, and any change inside `memory.cpp`
risks the machine. It is a decision for the owner, not a default.

### M7 - publish or propose (owner's decision)

Publishing the fork's package is the owner's; joining the official roster is
a change to Chimera's `official-cores.json` and the README, and is the
owner's. The alternative is a pull request of `feature/cpu-trace` to
ToolAssisted-run/chimera-core-gambatte. Either way the core's own CI runs the
whole gate and publishes a package.

## Test plan

The gate ran 52 checks before this work (43 pass, 9 skip on this machine: no
boot ROMs, no games); with the M3 legs below it runs 61 (52 pass, 9 skip).
The new legs follow its habits: name what is compared, compare the machine
and the stream of digests, and break each leg once to see it fail.

Add to `waterbox/run-gate.sh`, with the harness options M2 adds for the trace
and M6 adds for watch counting:

1. `trace:available` - the seven trace exports and the six register exports
   answer; `TraceGetHeader` is non-empty; the line count is 0 with tracing
   off, and the buffer is unchanged by a frame run with it off.
2. `trace:lines` - the test program for 300 frames, tracing on for frames
   50-60: every line matches
   `^(P[1-4] )?PC:[0-9A-F]{4}  OP:[0-9A-F]{2}( [0-9A-F]{2}){0,2}\tAF:.. ... LY:..$`;
   at least one line a frame; every `PC` is on the bus; the first line's
   opcode byte equals `PeekBus(0, PC)`.
3. `trace:determinism` - the test program for 600 frames with the same
   presses, once with tracing off and once on: the final WRAM dump, the
   picture and `GetExecutedCycles` are identical. Teeth: a build that writes
   one traced byte into a domain-visible place must fail this leg.
4. `trace:overflow` - a four-Game-Boy link machine traced for three frames
   without a drain (a harness option, so the normal once-a-frame drain is not
   changed) fills the 8 MiB buffer: the overflow flag is set, lines are
   dropped, nothing crashes, and the next drain returns what fit. A normal
   single-console frame drained every frame does not set it.
5. `trace:load` - enable tracing, run 30 frames, save a state, load it: the
   engine's next drain is empty, tracing is still on, and the following
   frames produce lines. Run the same state in a second process.
6. `trace:link` - a two-Game-Boy link run for 120 frames: lines with `P1` and
   `P2` both appear, and each prefix's PC is on its own bus.
7. `registers:read` - at a known point of the test program, A, BC, DE, HL, SP
   and PC equal what the cartridge itself stored in WRAM; native and sandbox
   agree.
8. `registers:write` - set PC to a small routine the test program contains and
   prove the run continues there; set A and prove the program reads it. A core
   without the write support reports 1 and the leg proves the refusal.
9. `registers:cycles` - 600 frames advance `GetExecutedCycles` by 600 *
   70,224 within the frame overrun, and the number equals `timeNow() * 2`.
10. `watch:exports` - all four required exports answer; `GetMemoryCallbackScopes`
    is `System Bus` for one console and one line per Game Boy for a link
    machine; a 60-frame run with no watch added is identical to a build
    without the exports, and the callback is never called.
11. `watch:execute` - a watch on an address the test program reaches at a
    known frame: exactly one call, kind 0, scope 0, that address, size 1; the
    frame completes and the final memory is unchanged. Teeth: watch one byte
    away and get no call.
12. `watch:read-write` - a read watch on a WRAM byte the program reads and a
    write watch on one it writes: both fire with the right address and kind;
    the write's value is 0, as the documentation says; a read watch does not
    fire for an opcode fetch, and an execute watch at the same address does.
13. `watch:load` - add a watch, save a state, load it, and the watch still
    fires in the next frames, which the engine promises. A table is invisible,
    so a state carries none: a second process that loads the state has no
    watch until its frontend adds its breakpoints again, and the leg proves
    both halves.
14. `watch:full` - add watches until `AddMemoryWatch` answers 0, prove the
    refusal is reported rather than silent, and prove removing one makes room
    for another.
15. `watch:any` - `CE_ANY_ADDRESS` on execute for 10 frames gives one call per
    instruction and stops when removed. Print the frame time with it on and
    off, so the documentation can say what it costs.
16. `watch:determinism` - 300 frames with a read watch and 300 with none: the
    same final memory, picture and `GetExecutedCycles`. Teeth: a build whose
    callback changes one byte must fail this leg.
17. `frontend:trace` - in Chimera's window (headless, as
    `tests/run-frontend.sh` already does): open the project, Tools > Trace
    Logger, start, run 30 frames, and see lines with two columns; log to a
    file and compare its first line with the engine's drained first line. On
    Linux and on Windows.
18. The contract tests against the package, unchanged.

Commands, once the harness options exist:

```sh
CHIMERA_ROOT=<chimera> bash waterbox/run-gate.sh
TMPDIR=$PWD/build/t bash tests/run-frontend.sh --chimera-root <chimera>
CHIMERA_CORES_DIR=<folder with the package> <chimera>/build/meson-linux/source/ui/test-packages
```

A note from building this checkout: `tests/hwtests.py` does
`sys.argv[1].split()`, so a runner path containing a space is split into two
arguments; every run then fails and the script stops before printing its
summary, which the gate reports as an empty failure. This checkout lives under
"Chimera Dev", so the gate was run through a space-free symlink
(`ln -s ... ~/gambatte`). The same workaround is needed until that line is
fixed; passing the runner as one argument, or taking a separate core argument,
is a small fix.

## Risks and open questions

- **Does the callback path change the machine?** `process<true>` does extra
  work between instructions (`updateHf2FromHf1`, the optional memory
  callbacks). It is upstream's own tracing path, but only the determinism legs
  prove it, for tracing and for watches separately. If it does diverge, the fix
  belongs in a patch to gambatte-core, which is a much larger decision, or in a
  tracer inside the adapter, which cannot see each instruction without the
  callback.
- **Gambatte's callbacks carry no value.** A watched write reports
  `value` 0 and `size` 1; a script that expects the byte being written gets 0.
  That is honest but limited. M6b's patch is the only way to change it, and it
  puts a change inside `memory.cpp` between the machine and its replay.
- **The any-address watch is expensive.** One guest-to-host call per access,
  and for execute that is about a million a second. The engine offers it and
  the core accepts it; the plan must say in the documentation that the Trace
  Logger is the cheaper way to see everything, and the measurement leg must
  give the number.
- **A hit does not stop the machine.** The waterbox ABI cannot pause mid-frame,
  so a breakpoint is delivered during the frame and the frontend decides at the
  boundary what to show. A person expecting a BizHawk-style stop will notice;
  say so in the documentation.
- **Capacity.** Sixty-four addresses per kind per scope covers ordinary
  debugging and not every tool that adds a callback per byte. A refusal is
  reported, never a silent miss.
- **Prefetched opcodes.** When the CPU prefetches, `result[1]` is the PC after
  the fetch, while `result[12]` is the instruction that will execute. The
  header and documentation must say what the PC column means; a reader
  comparing it with a disassembly will notice. Decide whether to print
  `PC - 1` when `result[11]` is set, and prove the choice against a known
  routine.
- **Volume.** 4.7 MiB a frame on a four-Game-Boy link machine is a lot for the
  Trace Logger's 10,000-line window. It keeps a bounded tail and logs the
  rest; the core must not quietly truncate below 8 MiB.
- **Speed.** Tracing may halve the frame rate. Measure before and after;
  the fixed-width formatter is the fallback.
- **Windows.** The guest is one file; nothing here is host-specific, but the
  frontend leg must run there, as `new-core.md` insists.
- **A future Chimera.** This plan depends only on the engine's documented
  optional exports. If their names change, the core changes in one file.

## Decisions for the owner

1. Create the fork and choose its name, or work only in a local branch until
   the feature is proved.
2. Whether the fork's CI publishes packages to the fork, and whether the
   feature is offered upstream as a pull request.
3. Whether M5 (mnemonics) and M6a (address-hit breakpoints and watchpoints)
   are in scope now or later.
4. Whether M6b's upstream patch is acceptable: it is the only way to see the
   value being written, and it costs a rebase at every pin move.
5. Whether a single dirty line in the trace is acceptable for the debugger's
   "step" behaviour, which the waterbox ABI cannot provide mid-frame: this
   plan offers tracing and registers, not single-stepping.

## Done means

- The register and trace groups are exported, and `SetRegisterValue` and
  `GetExecutedCycles` answer.
- The gate's new legs pass on native and sandbox, every one of them has been
  seen to fail once, and the existing 43 still pass.
- If M6a is taken: the four memory-callback exports answer, a breakpoint and a
  watchpoint fire on the right address with the documented zero value, a
  savestate load keeps a watch, and a full table is refused, not silently
  dropped.
- The Trace Logger shows lines in Chimera CSX on Windows, and the package's
  `kit.trace` window opens in upstream Chimera, from the same package.
- Tracing and watches change neither the final memory, the picture, nor the
  cycle count.
- `docs/PLAN.md` names the games and test content actually tried; anything not
  tried is said to be not tried.
- README, BUILDING, AGENTS and PLAN describe the repository as it is.
