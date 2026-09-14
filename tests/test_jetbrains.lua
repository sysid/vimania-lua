-- Tests for the JetBrains opener.
--
-- The decision logic is kept pure (`plan`) so it can be tested without launching an IDE;
-- only `open` touches processes. One fact drives the decision:
--   * is the IDE running at all? -> if not, tell the user to start it (no cold start)

local jb = require('vimania.jetbrains')

describe('jetbrains', function()
  describe('plan', function()
    local base = {
      ide = 'idea',
      label = 'IntelliJ IDEA',
      bin = '/Applications/IntelliJ IDEA.app/Contents/MacOS/idea',
      root = '/Users/x/repo',
      fullpath = '/Users/x/repo/migration/scripts/schema.sql',
      line = 777,
    }

    local function facts(overrides)
      return vim.tbl_extend('force', base, overrides or {})
    end

    it('should ask the user to start the IDE when it is not running', function()
      local p = jb.plan(facts({ running = false }))
      assert.are.equal('not_running', p.action)
      assert.is_nil(p.cmd)
      assert.is_truthy(p.message:find('IntelliJ IDEA', 1, true))
    end)

    -- Regression: the opener used to gate the jump on recentProjects.xml, but the IDE
    -- only flushes that file lazily (on exit / settings save), so a project opened
    -- minutes or days ago is routinely absent from it. The gate then bounced every
    -- jump into "opening the project, try again" - a loop that could never resolve,
    -- because re-opening an already-open project does not rewrite the file either.
    it('should jump even though the IDE never advertised the project as open', function()
      local p = jb.plan(facts({ running = true }))
      assert.are.equal('goto', p.action)
      assert.are.same({
        base.bin,
        '--line',
        '777',
        '/Users/x/repo/migration/scripts/schema.sql',
      }, p.cmd)
      assert.is_nil(p.message)
    end)

    it('should pass a column when one was parsed', function()
      local p = jb.plan(facts({
        running = true,
        line = 777,
        col = 13,
      }))
      assert.are.same({
        base.bin,
        '--line',
        '777',
        '--column',
        '13',
        '/Users/x/repo/migration/scripts/schema.sql',
      }, p.cmd)
    end)

    -- these two cases assert on *absent* fields, so they are spelled out in full
    -- rather than derived from `facts()` (tbl_extend cannot override to nil)

    it('should omit --line when the reference carries no line number', function()
      local p = jb.plan({
        ide = 'idea',
        label = 'IntelliJ IDEA',
        bin = base.bin,
        root = '/Users/x/repo',
        fullpath = '/Users/x/repo/migration/scripts/schema.sql',
        running = true,
      })
      assert.are.same({ base.bin, '/Users/x/repo/migration/scripts/schema.sql' }, p.cmd)
    end)

    it('should refuse to act when the file is outside any git repository', function()
      local p = jb.plan({
        ide = 'idea',
        label = 'IntelliJ IDEA',
        bin = base.bin,
        fullpath = '/tmp/loose/file.sql',
        line = 12,
        running = true,
      })
      assert.are.equal('no_root', p.action)
      assert.is_nil(p.cmd)
    end)
  end)
end)
