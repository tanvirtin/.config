local Timer = require('core.Timer')
local console = require('core.console')
local motion = require('ui.design.motion')
local clock = require('ui.clock')
local animation = require('ui.animation')

local eq = assert.are.same

describe('ui.clock:', function()
  local original_now, original_notify, reports

  before_each(function()
    original_now = Timer.now
    original_notify = console.notify_now
    reports = {}
    console.notify_now = function(message, level)
      reports[#reports + 1] = { message, level }
    end
  end)

  after_each(function()
    clock.stop()
    Timer.now = original_now
    console.notify_now = original_notify
  end)

  it('starts its timer when the first step is added and closes it with the last one', function()
    eq(false, clock.running())

    clock.add('a', function() end)
    clock.add('b', function() end)
    eq(true, clock.running())
    eq(2, clock.count())
    eq(motion.FRAME_MS, clock.interval())

    clock.remove('a')
    eq(true, clock.running())

    clock.remove('b')
    eq(false, clock.running())
    eq(0, clock.count())
  end)

  it('restarts its timer on the next add after it closed', function()
    clock.add('a', function() end)
    clock.remove('a')
    clock.add('b', function() end)

    eq(true, clock.running())
  end)

  it('replaces the step of a key that is added again', function()
    local calls = {}

    clock.add('a', function()
      calls[#calls + 1] = 'first'
      return true
    end)
    clock.add('a', function()
      calls[#calls + 1] = 'second'
      return true
    end)
    clock.step(1)

    eq(1, clock.count())
    eq({ 'second' }, calls)
  end)

  it('calls the steps in insertion order, with the given time', function()
    local calls = {}

    for _, key in ipairs({ 'c', 'a', 'b' }) do
      clock.add(key, function(now)
        calls[#calls + 1] = { key, now }
      end)
    end
    clock.step(42)

    eq({ { 'c', 42 }, { 'a', 42 }, { 'b', 42 } }, calls)
  end)

  it('removes a step that returns false or nothing, and keeps one that returns true', function()
    local calls = {}

    clock.add('stop', function()
      return false
    end)
    clock.add('quiet', function() end)
    clock.add('keep', function()
      return true
    end)
    clock.step(1)
    clock.step(2)

    eq(1, clock.count())
    eq(true, clock.running())
    clock.add('keep', function()
      calls[#calls + 1] = true
    end)
    clock.step(3)
    eq({ true }, calls)
  end)

  it('removes a step that throws and keeps the others running', function()
    local calls = 0

    clock.add('broken', function()
      error('boom')
    end)
    clock.add('steady', function()
      calls = calls + 1
      return true
    end)
    clock.step(1)
    clock.step(2)

    eq(1, clock.count())
    eq(2, calls)
  end)

  it('reports a step that throws once, as a warning, and then removes it', function()
    clock.add('broken', function()
      error('boom', 0)
    end)

    clock.step(1)
    clock.step(2)

    eq({ { 'animation stopped: boom', 'warn' } }, reports)
    eq(0, clock.count())
  end)

  it('reports nothing for a step that returns false', function()
    clock.add('stop', function()
      return false
    end)

    clock.step(1)

    eq({}, reports)
    eq(0, clock.count())
  end)

  it('lets a step remove another step, which then does not run that frame', function()
    local calls = {}

    clock.add('first', function()
      calls[#calls + 1] = 'first'
      clock.remove('second')
      return true
    end)
    clock.add('second', function()
      calls[#calls + 1] = 'second'
      return true
    end)
    clock.step(1)

    eq({ 'first' }, calls)
    eq(1, clock.count())
  end)

  it('lets a step add a step that runs from the next frame on', function()
    local calls = {}

    clock.add('spawner', function()
      calls[#calls + 1] = 'spawner'
      clock.add('child', function()
        calls[#calls + 1] = 'child'
        return true
      end)
      return true
    end)
    clock.step(1)
    eq({ 'spawner' }, calls)

    clock.step(2)
    eq({ 'spawner', 'spawner', 'child' }, calls)
  end)

  it('does nothing to an unknown key', function()
    clock.remove('missing')

    eq(0, clock.count())
    eq(false, clock.running())
  end)

  it('removes everything and closes the timer on stop', function()
    clock.add('a', function() end)
    clock.add('b', function() end)
    clock.stop()

    eq(0, clock.count())
    eq(false, clock.running())
  end)

  it('runs its steps on the timer, with the clock', function()
    local seen = {}

    Timer.now = function()
      return 77
    end
    clock.add('clock', function(now)
      seen[#seen + 1] = now
      return true
    end)

    vim.wait(500, function()
      return #seen >= 2
    end, 10)

    assert.is_true(#seen >= 2)
    eq(77, seen[1])
  end)

  it('runs a step-rate subscriber once a step, in the frame that starts the step', function()
    local frames, steps = 0, 0

    clock.add('frame', function()
      frames = frames + 1
      return true
    end)
    clock.add('step', function()
      steps = steps + 1
      return true
    end, { rate = clock.RATE.step })

    local expected_frames = math.floor(299 / clock.FRAME_MS) + 1

    for now = 0, 299, clock.FRAME_MS do
      clock.step(now)
    end

    eq(expected_frames, frames)
    eq(3, steps)
  end)

  it('skips a hidden subscriber without dropping it', function()
    local shown, calls = false, 0

    clock.add('view', function()
      calls = calls + 1
      return true
    end, {
      visible = function()
        return shown
      end,
    })

    clock.step(0)
    eq(0, calls)
    eq(1, clock.count())

    shown = true
    clock.step(100)
    eq(1, calls)
  end)

  it('treats a visibility check that throws as hidden', function()
    local calls = 0

    clock.add('view', function()
      calls = calls + 1
      return true
    end, {
      visible = function()
        error('gone')
      end,
    })

    clock.step(0)
    eq(0, calls)
  end)

  it('hands a step that throws to its own error handler instead of the warning', function()
    local seen

    clock.add('owned', function()
      error('boom', 0)
    end, {
      on_error = function(err)
        seen = err
      end,
    })

    clock.step(0)

    eq('boom', seen)
    eq({}, reports)
    eq(false, clock.has('owned'))
  end)

  it('counts one beat a frame, whatever its subscribers', function()
    local before = clock.beats()

    clock.add('a', function()
      return true
    end)
    clock.add('b', function()
      return true
    end, { rate = clock.RATE.step })
    clock.step(0)
    clock.step(33)

    eq(before + 2, clock.beats())
  end)

  it(
    'beats at the step rate while only step subscribers are left, and at the frame rate while any frame one is',
    function()
      clock.add('step', function()
        return true
      end, { rate = clock.RATE.step })
      eq(clock.STEP_MS, clock.interval())

      clock.add('frame', function()
        return true
      end)
      eq(clock.FRAME_MS, clock.interval())

      clock.remove('frame')
      eq(clock.STEP_MS, clock.interval())

      clock.remove('step')
      eq(nil, clock.interval())
    end
  )
end)

describe('ui.animation with the editor clock:', function()
  local animator

  after_each(function()
    animator.close()
  end)

  it('ticks on its own timer until idle', function()
    animator = animation.timeline()

    local calls = 0

    animator.add('a', function()
      calls = calls + 1

      return calls < 3
    end)

    vim.wait(500, function()
      return not animator.is_running()
    end)

    eq(3, calls)
    assert.is_false(animator.is_running())
  end)

  it('stops and reports when an animation errors', function()
    local failure

    animator = animation.timeline({
      visible = function()
        return true
      end,
      on_error = function(err)
        failure = err
      end,
    })
    animator.add('bad', function()
      error('boom')
    end)

    vim.wait(500, function()
      return failure ~= nil
    end)

    assert.truthy(tostring(failure):find('boom', 1, true))
    assert.is_false(animator.is_running())
    eq(0, animator.count())
  end)

  it('finishes its animations at their end while hidden, and lets the clock go', function()
    local seen = {}

    animator = animation.timeline({
      visible = function()
        return false
      end,
      on_error = error,
    })
    animator.add('fade', function(now)
      seen[#seen + 1] = now

      return now < 1000
    end)

    clock.step(0)

    eq({ math.huge }, seen)
    eq(0, animator.count())
    assert.is_false(animator.is_running())
  end)
end)
