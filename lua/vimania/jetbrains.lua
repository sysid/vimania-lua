-- JetBrains IDE opener for vimania.nvim
--
-- Sends a resolved target to a *running* IntelliJ IDEA or PyCharm via the IDE's
-- CLI launcher, which reuses the existing instance:
--     <App>.app/Contents/MacOS/<exe> --line <n> [--column <n>] <abs path>
--
-- Cold starts are deliberately not handled: the IDE needs tens of seconds to open
-- and index a project, and a jump fired into a half-open frame lands in LightEdit
-- or makes the IDE adopt the *file's* directory as a project root. If the IDE is
-- not running the user is told to start it.
--
-- There is deliberately no "is this project open?" gate. The only cheap signal for
-- that is recentProjects.xml, and the IDE flushes it lazily (on exit / settings
-- save) rather than on project open - observed two days stale, with a project that
-- had been open for hours missing from it entirely. Gating on it turned every jump
-- into an unresolvable "opening the project, try again" loop, since re-opening an
-- already-open project does not rewrite the file either. The per-project cache
-- directory proves a project was once opened, never that it is still open, so no
-- reliable substitute exists. We now trust the launcher to route the file itself.

local M = {}

local IDES = {
  idea = {
    label = 'IntelliJ IDEA',
    app = 'IntelliJ IDEA.app',
    exe = 'idea',
  },
  pycharm = {
    label = 'PyCharm',
    app = 'PyCharm.app',
    exe = 'pycharm',
  },
}

function M.ides()
  return IDES
end

-- Decide what to do. Pure: every fact is injected, nothing is probed here.
function M.plan(facts)
  local label = facts.label or 'the IDE'

  if not facts.root then
    return {
      action = 'no_root',
      level = vim.log.levels.WARN,
      message = 'not inside a git repository - cannot determine the project root',
    }
  end

  if not facts.running then
    return {
      action = 'not_running',
      level = vim.log.levels.WARN,
      message = string.format('%s is not running. Start it, then try again.', label),
    }
  end

  local cmd = { facts.bin }
  if facts.line then
    cmd[#cmd + 1] = '--line'
    cmd[#cmd + 1] = tostring(facts.line)
    if facts.col then
      cmd[#cmd + 1] = '--column'
      cmd[#cmd + 1] = tostring(facts.col)
    end
  end
  cmd[#cmd + 1] = facts.fullpath

  return { action = 'goto', cmd = cmd }
end

-- Locate the IDE launcher. An explicit config path wins; otherwise the Toolbox
-- and system application directories are searched.
function M.binary(ide)
  local spec = IDES[ide]
  if not spec then
    return nil
  end

  local configured = require('vimania.config').get('openers.' .. ide .. '.bin')
  if configured and vim.fn.executable(configured) == 1 then
    return configured
  end

  for _, dir in ipairs({ vim.fn.expand('~/Applications'), '/Applications' }) do
    local bin = dir .. '/' .. spec.app .. '/Contents/MacOS/' .. spec.exe
    if vim.fn.executable(bin) == 1 then
      return bin
    end
  end

  return nil
end

function M.is_running(ide)
  local spec = IDES[ide]
  if not spec then
    return false
  end

  local pattern = spec.app .. '/Contents/MacOS/' .. spec.exe
  vim.fn.systemlist({ 'pgrep', '-f', pattern })
  return vim.v.shell_error == 0
end

-- Send a resolved target to the IDE.
function M.open(ide, target)
  local spec = IDES[ide]
  if not spec then
    vim.notify('[vimania] Unknown IDE: ' .. tostring(ide), vim.log.levels.ERROR)
    return
  end

  local bin = M.binary(ide)
  if not bin then
    vim.notify(
      string.format('[vimania] %s launcher not found - set openers.%s.bin', spec.label, ide),
      vim.log.levels.ERROR
    )
    return
  end

  local utils = require('vimania.utils')

  local plan = M.plan({
    ide = ide,
    label = spec.label,
    bin = bin,
    root = target.root or utils.git_root(target.fullpath),
    fullpath = target.fullpath,
    line = target.line,
    col = target.col,
    running = M.is_running(ide),
  })

  if plan.message then
    vim.notify('[vimania] ' .. plan.message, plan.level or vim.log.levels.INFO)
  end

  if not plan.cmd then
    return
  end

  vim.system(plan.cmd, { detach = true }, function(result)
    if result.code ~= 0 then
      vim.schedule(function()
        vim.notify(
          string.format('[vimania] %s failed: %s', spec.label, result.stderr or ''),
          vim.log.levels.ERROR
        )
      end)
    end
  end)
end

return M
