-- Tests for the JetBrains opener.
--
-- The decision logic is kept pure (`plan`) so it can be tested without launching an IDE;
-- only `open` touches processes. Two facts drive the decision:
--   * is the IDE running at all?          -> if not, tell the user to start it (no cold start)
--   * is the git root open as a project?  -> if not, ask the IDE to open it first

local jb = require('vimania.jetbrains')

local RECENT_PROJECTS_XML = [[
<application>
  <component name="RecentProjectsManager">
    <option name="additionalInfo">
      <map>
        <entry key="$USER_HOME$/dev/los/los-cha">
          <value>
            <RecentProjectMetaInfo frameTitle="los-cha" opened="true">
              <option name="projectOpenTimestamp" value="1757500000000" />
            </RecentProjectMetaInfo>
          </value>
        </entry>
        <entry key="$USER_HOME$/dev/los/los-tariffdb">
          <value>
            <RecentProjectMetaInfo frameTitle="los-tariffdb">
              <option name="projectOpenTimestamp" value="1757400000000" />
            </RecentProjectMetaInfo>
          </value>
        </entry>
      </map>
    </option>
  </component>
</application>
]]

describe('jetbrains', function()
  local home = vim.fn.expand('~')

  describe('parse_open_projects', function()
    it('should return only projects flagged as opened', function()
      local open = jb.parse_open_projects(RECENT_PROJECTS_XML)
      assert.is_true(open[home .. '/dev/los/los-cha'])
      assert.is_nil(open[home .. '/dev/los/los-tariffdb'])
    end)

    it('should expand the $USER_HOME$ placeholder to an absolute path', function()
      local open = jb.parse_open_projects(RECENT_PROJECTS_XML)
      for path in pairs(open) do
        assert.are.equal('/', path:sub(1, 1))
      end
    end)

    it('should tolerate empty or malformed input', function()
      assert.are.same({}, jb.parse_open_projects(''))
      assert.are.same({}, jb.parse_open_projects(nil))
      assert.are.same({}, jb.parse_open_projects('<application></application>'))
    end)
  end)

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
      local p = jb.plan(facts({ running = false, open_projects = {} }))
      assert.are.equal('not_running', p.action)
      assert.is_nil(p.cmd)
      assert.is_truthy(p.message:find('IntelliJ IDEA', 1, true))
    end)

    it('should open the git root when the IDE runs but the project is not open', function()
      local p = jb.plan(facts({ running = true, open_projects = {} }))
      assert.are.equal('open_project', p.action)
      assert.are.same({ base.bin, '/Users/x/repo' }, p.cmd)
      assert.is_truthy(p.message:find('/Users/x/repo', 1, true))
    end)

    it('should jump straight to the line when the project is already open', function()
      local p = jb.plan(facts({ running = true, open_projects = { ['/Users/x/repo'] = true } }))
      assert.are.equal('goto', p.action)
      assert.are.same({
        base.bin,
        '--line',
        '777',
        '/Users/x/repo/migration/scripts/schema.sql',
      }, p.cmd)
    end)

    it('should pass a column when one was parsed', function()
      local p = jb.plan(facts({
        running = true,
        open_projects = { ['/Users/x/repo'] = true },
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
        open_projects = { ['/Users/x/repo'] = true },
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
        open_projects = {},
      })
      assert.are.equal('no_root', p.action)
      assert.is_nil(p.cmd)
    end)
  end)
end)
