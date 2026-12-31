local jit_util = require('jit.util')
local names = require('jit.vmdef').bcnames
local audit = {}
local counts = {
  prototypes = 0,
  instructions = 0,
  moves = 0,
  compare_then_test = 0,
  arithmetic_copies = 0,
  arithmetic_literal = 0,
  return_copy = 0,
}
local comparisons = { ISLT = true, ISGE = true, ISLE = true, ISGT = true, ISEQV = true, ISNEV = true }
local arithmetic = { ADDVV = true, SUBVV = true, MULVV = true, DIVVV = true, MODVV = true }

function audit.decode(word)
  local offset = bit.band(word, 255) * 6
  return {
    op = names:sub(offset + 1, offset + 6):gsub(' ', ''),
    a = bit.band(bit.rshift(word, 8), 255),
    b = bit.rshift(word, 24),
    c = bit.band(bit.rshift(word, 16), 255),
    d = bit.rshift(word, 16),
  }
end

function audit.materializesCondition(code, pc)
  if pc < 7 or not comparisons[code[pc - 6].op] then return false end
  local yes, no = code[pc - 2], code[pc - 4]
  return code[pc - 5].op == 'JMP'
    and code[pc - 5].d == 0x8002
    and no.op == 'KPRI'
    and no.d == 1
    and code[pc - 3].op == 'JMP'
    and code[pc - 3].d == 0x8001
    and yes.op == 'KPRI'
    and yes.d == 2
    and yes.a == no.a
    and code[pc - 1].op == 'ISF'
    and code[pc - 1].d == yes.a
end

function audit.visit(fn)
  local info = jit_util.funcinfo(fn)
  counts.prototypes = counts.prototypes + 1
  local code = {}
  for pc = 1, info.bytecodes - 1 do
    local ins = audit.decode((jit_util.funcbc(fn, pc)))
    code[pc] = ins
    counts.instructions = counts.instructions + 1
    local prev, lhs = code[pc - 1], code[pc - 2]
    if ins.op == 'MOV' then
      counts.moves = counts.moves + 1
    elseif ins.op == 'JMP' and audit.materializesCondition(code, pc) then
      counts.compare_then_test = counts.compare_then_test + 1
    elseif ins.op == 'RET1' and prev and prev.op == 'MOV' and prev.a == ins.a then
      counts.return_copy = counts.return_copy + 1
    elseif arithmetic[ins.op] and prev and prev.a == ins.c then
      if prev.op == 'KSHORT' then
        counts.arithmetic_literal = counts.arithmetic_literal + 1
      elseif prev.op == 'MOV' and lhs and lhs.op == 'MOV' and lhs.a == ins.b then
        counts.arithmetic_copies = counts.arithmetic_copies + 1
      end
    end
  end
  for i = 1, info.gcconsts do
    local child = jit_util.funck(fn, -i)
    if type(child) == 'proto' then audit.visit(child) end
  end
end

local path = assert(arg[1], 'expected a compiled Vex bundle path')
audit.visit(assert(loadfile(path, 'b')))
print(vim.json.encode(counts))
