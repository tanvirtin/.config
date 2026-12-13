local deferral = require('agent.tools.deferral')

local eq = assert.are.same

local function capture(fn, ...)
  local ok, err = pcall(fn, ...)
  eq(false, ok)

  return type(err) == 'table' and err.message or err
end

local function build_pending(requirement)
  return { tool_call_id = 'call_1', tool_name = 'pick', requirement = requirement, arguments = {} }
end

local BRANCH =
  { kind = 'user_answer', question = 'Which branch?', answer_schema = { type = 'string', enum = { 'main', 'dev' } } }

local RELEASE = {
  kind = 'user_answer',
  question = 'How should we release?',
  answer_schema = {
    type = 'object',
    properties = { branch = { type = 'string' }, force = { type = 'boolean' }, retries = { type = 'integer' } },
    required = { 'branch' },
  },
}

describe('agent.tools.deferral:', function()
  describe('requirements', function()
    it('accepts approval, external results, and a user answer with a question', function()
      eq({ kind = 'approval' }, deferral.validate_requirement({ kind = 'approval' }))
      eq({ kind = 'external_result' }, deferral.validate_requirement({ kind = 'external_result' }))
      eq(BRANCH, deferral.validate_requirement(BRANCH))
      eq(RELEASE, deferral.validate_requirement(RELEASE))
    end)

    it('refuses an unknown kind, a missing question, and a schema it cannot check', function()
      eq('Unknown tool requirement kind: question', capture(deferral.validate_requirement, { kind = 'question' }))
      eq(
        'A user_answer requirement needs a question',
        capture(deferral.validate_requirement, { kind = 'user_answer', question = '' })
      )
      eq(
        'answer_schema has unsupported type array',
        capture(
          deferral.validate_requirement,
          { kind = 'user_answer', question = 'q', answer_schema = { type = 'array' } }
        )
      )
      eq(
        'answer_schema.where cannot nest an object',
        capture(deferral.validate_requirement, {
          kind = 'user_answer',
          question = 'q',
          answer_schema = { type = 'object', properties = { where = { type = 'object' } } },
        })
      )
      eq(
        'answer_schema requires undeclared property branch',
        capture(deferral.validate_requirement, {
          kind = 'user_answer',
          question = 'q',
          answer_schema = { type = 'object', properties = {}, required = { 'branch' } },
        })
      )
    end)

    it('derives the requirement of a tool that defers by declaration', function()
      eq({ kind = 'approval' }, deferral.build_declared_requirement('approval'))
      eq({ kind = 'external_result' }, deferral.build_declared_requirement('external_result'))
      eq('Tools of kind function do not defer', capture(deferral.build_declared_requirement, 'function'))
    end)

    it('raises a deferral that carries the validated requirement', function()
      local ok, err = pcall(deferral.request_user_answer, 'Which branch?', BRANCH.answer_schema)

      eq(false, ok)
      eq('Deferred', err.kind)
      eq(BRANCH, err.requirement)
    end)
  end)

  describe('resolutions', function()
    it('accepts an approval or a denial for an approval, and nothing else', function()
      local approval = build_pending({ kind = 'approval' })
      local approve = { kind = 'approval', approved = true, arguments = { path = 'x' } }

      eq(approve, deferral.validate_resolution(approval, approve))
      eq(true, deferral.is_approved(approve))
      eq(false, deferral.is_approved(deferral.validate_resolution(approval, { kind = 'approval', approved = false })))
      eq(
        'Invalid resolution for tool call call_1 (approval): expected { kind = "approval", approved = true|false }',
        capture(deferral.validate_resolution, approval, { kind = 'retry', message = 'again' })
      )
    end)

    it('takes a value of the matching kind, or a retry or failure, for results and answers', function()
      local external = build_pending({ kind = 'external_result' })

      eq(
        { kind = 'external_result', value = 7 },
        deferral.validate_resolution(external, { kind = 'external_result', value = 7 })
      )
      eq(
        { kind = 'retry', message = 'again' },
        deferral.validate_resolution(external, { kind = 'retry', message = 'again' })
      )
      eq(
        { kind = 'failure', message = 'gone' },
        deferral.validate_resolution(external, { kind = 'failure', message = 'gone' })
      )
      eq(
        'Invalid resolution for tool call call_1 (external_result): expected kind external_result, got user_answer',
        capture(deferral.validate_resolution, external, { kind = 'user_answer', value = 7 })
      )
      eq(
        'Invalid resolution for tool call call_1 (external_result): external_result needs a value',
        capture(deferral.validate_resolution, external, { kind = 'external_result' })
      )
      eq(
        'Tool call results need to be provided for all deferred tool calls.',
        capture(deferral.validate_resolution, external, nil)
      )
    end)

    it('checks an answer against its schema, naming the field that is wrong', function()
      local branch, release = build_pending(BRANCH), build_pending(RELEASE)

      eq(
        { kind = 'user_answer', value = 'dev' },
        deferral.validate_resolution(branch, { kind = 'user_answer', value = 'dev' })
      )
      eq(
        'Invalid resolution for tool call call_1 (user_answer): answer must be of type string',
        capture(deferral.validate_resolution, branch, { kind = 'user_answer', value = 42 })
      )

      local answer = { branch = 'main', force = false, retries = 2 }
      eq(answer, deferral.validate_resolution(release, { kind = 'user_answer', value = answer }).value)

      local function reject(value)
        return capture(deferral.validate_resolution, release, { kind = 'user_answer', value = value })
      end

      eq('Invalid resolution for tool call call_1 (user_answer): answer.branch is required', reject({ force = true }))
      eq(
        'Invalid resolution for tool call call_1 (user_answer): answer.retries must be of type integer',
        reject({ branch = 'main', retries = 1.5 })
      )
      eq(
        'Invalid resolution for tool call call_1 (user_answer): answer.color is not an expected field',
        reject({ branch = 'main', color = 'red' })
      )
      eq('Invalid resolution for tool call call_1 (user_answer): answer must be of type object', reject('main'))
    end)

    it('accepts any answer when the question has no schema', function()
      local open = build_pending({ kind = 'user_answer', question = 'Anything?' })

      eq(
        { kind = 'user_answer', value = { 1, 2 } },
        deferral.validate_resolution(open, { kind = 'user_answer', value = { 1, 2 } })
      )
    end)
  end)
end)
