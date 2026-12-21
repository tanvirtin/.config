local read_only = require('agent_ui.permission_rules.read_only')

local eq = assert.are.same

describe('agent_ui.permission_rules.read_only:', function()
  local function allowed(command)
    return read_only.command(command)
  end

  it('allows commands that only read', function()
    for _, command in ipairs({
      'git show --stat 5f06c5b aa80cfb | cat',
      'git -C /repo log --oneline -30',
      'git branch --show-current',
      'git branch -a --contains 592ad76',
      'rtk proxy grep -rn "steer" lua/agent_ui | head -20',
      'cd /repo && git log --oneline -20 2>/dev/null',
      'wc -l lua/a.lua lua/b.lua; echo "--- done"',
      'sed -n \'40,60p\' lua/a.lua',
      'sed -E \'s/^(input|list):set_keymap/SK/\' a.txt',
      'find . -name "*.lua" -type f | sort | uniq -c',
      'stylua --check lua/a.lua 2>&1 | head -60; echo "exit=$?"',
      'gh run list --limit 30',
      'gh run view 123 --log-failed',
      'test -e a.lua && echo PRESENT || echo ABSENT',
    }) do
      eq(true, allowed(command), command)
    end
  end)

  it('allows the loops, process substitution and scratch files a reviewer writes', function()
    eq(
      true,
      allowed(
        'awk \'/^function SessionPicker:_bind/{p=1} p&&/^end/{print; exit} p\' /tmp/old.lua | grep -o "[a-z]*:set_keymap" > /tmp/old_km.txt; wc -l < <(awk \'{print}\' keys.lua)'
      )
    )
    eq(true, allowed('for f in rows detail list; do grep -oE "^function [a-z_]+" $f.lua | sed "s/^/$f /"; done'))
    eq(true, allowed('comm -23 /tmp/a.txt <(sort -u /tmp/b.txt)'))
    eq(true, allowed('git show 5f06c5b^:lua/a.lua > /tmp/r3_old_SP.lua'))
  end)

  it('refuses programs that are not known to only read', function()
    for _, command in ipairs({
      'rm -rf lua',
      'make test',
      'xargs rm',
      'env FOO=1 rm a',
      'python3 -c "print(1)"',
      'curl https://example.com',
      '/bin/rm a',
      'rtk gain',
      'tee /tmp/a',
    }) do
      eq(false, allowed(command), command)
    end
  end)

  it('refuses git and gh commands that change state', function()
    for _, command in ipairs({
      'git commit -m x',
      'git checkout main',
      'git -c core.pager=sh log',
      'git branch -D main',
      'git branch new',
      'git diff --output=lua/a.lua',
      'git grep -O vim foo',
      'gh pr merge 1',
      'gh api repos/x/y -X DELETE',
    }) do
      eq(false, allowed(command), command)
    end
  end)

  it('refuses read programs used to write or run', function()
    for _, command in ipairs({
      'sed -i "s/a/b/" lua/a.lua',
      'sed -ni "p" lua/a.lua',
      'sed "w /etc/x" lua/a.lua',
      'sed "s/a/b/w out" lua/a.lua',
      'sed "1e id" lua/a.lua',
      'sed -e\'1e id\' lua/a.lua',
      'sed -f/tmp/evil lua/a.lua',
      'awk \'{system("rm a")}\' lua/a.lua',
      'awk -F : \'{system("rm a")}\' lua/a.lua',
      'awk -v x=1 \'{system("rm a")}\' lua/a.lua',
      'awk -f/tmp/evil lua/a.lua',
      'awk \'{print > "out"}\' lua/a.lua',
      'awk -f prog.awk lua/a.lua',
      'tree -o/tmp/out',
      'tree --output=/tmp/out',
      'find . -name x -delete',
      'find . -exec rm {} \\;',
      'sort -o lua/a.lua lua/a.lua',
      'uniq in.txt out.txt',
      'rg --pre ./evil foo',
      'stylua lua/a.lua',
    }) do
      eq(false, allowed(command), command)
    end
  end)

  it('refuses redirects outside the scratch directory, substitutions it cannot see and background jobs', function()
    for _, command in ipairs({
      'echo x > lua/a.lua',
      'echo x >> ~/.zshrc',
      'echo x > /tmp/../etc/passwd',
      'echo x &> lua/a.lua',
      'cat a | sh',
      'echo `rm a`',
      'echo "$(rm a)"',
      'cat $(rm a)',
      'sleep 1 &',
      'cat <<EOF\nx\nEOF',
      'echo >',
      'echo "unterminated',
      '',
    }) do
      eq(false, allowed(command), command)
    end
  end)

  it('allows only a shell tool whose command is read-only', function()
    eq(true, read_only.allows({ tool = 'Bash', input = { command = 'git status' } }))
    eq(true, read_only.allows({ tool = 'run_command', input = { CommandLine = 'git status' } }))
    eq(false, read_only.allows({ tool = 'run_command', input = { CommandLine = 'rm a' } }))
    eq(false, read_only.allows({ tool = 'Bash', input = { command = 'rm a' } }))
    eq(false, read_only.allows({ tool = 'Write', input = { command = 'git status' } }))
    eq(false, read_only.allows({ tool = 'Bash' }))
    eq(false, read_only.allows(nil))
  end)
end)
