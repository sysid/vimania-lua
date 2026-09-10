-- Tests for target resolution: delimiter stripping, :line[:col] suffixes, base-dir resolution.
-- Motivating case: review documents written to <git-root>/thoughts/reviews/ that reference
-- source files by a git-root-relative path inside backticks, e.g.
--   - **Where**: `migration/scripts/schema.sql:777`

local utils = require('vimania.utils')

describe('resolve_target', function()
  describe('delimiter stripping', function()
    it('should strip surrounding backticks from a markdown code span', function()
      local t = utils.resolve_target('`migration/scripts/schema.sql:777`', { base_dirs = { '/tmp' } })
      assert.are.equal('migration/scripts/schema.sql', t.path)
      assert.are.equal(777, t.line)
    end)

    it('should strip surrounding double and single quotes', function()
      assert.are.equal('a/b.md', utils.resolve_target('"a/b.md"', { base_dirs = { '/tmp' } }).path)
      assert.are.equal('a/b.md', utils.resolve_target("'a/b.md'", { base_dirs = { '/tmp' } }).path)
    end)

    it('should strip angle brackets used for autolinks', function()
      assert.are.equal('a/b.md', utils.resolve_target('<a/b.md>', { base_dirs = { '/tmp' } }).path)
    end)

    it('should strip trailing sentence punctuation', function()
      assert.are.equal('a/b.md', utils.resolve_target('a/b.md,', { base_dirs = { '/tmp' } }).path)
      assert.are.equal('a/b.md', utils.resolve_target('a/b.md.', { base_dirs = { '/tmp' } }).path)
    end)

    it('should leave an undelimited path untouched', function()
      assert.are.equal('a/b.md', utils.resolve_target('a/b.md', { base_dirs = { '/tmp' } }).path)
    end)
  end)

  describe('line and column suffixes', function()
    it('should split a :line suffix', function()
      local t = utils.resolve_target('src/main.java:52', { base_dirs = { '/tmp' } })
      assert.are.equal('src/main.java', t.path)
      assert.are.equal(52, t.line)
      assert.is_nil(t.col)
    end)

    it('should split a :line:col suffix as emitted by ripgrep', function()
      local t = utils.resolve_target('src/main.java:52:13', { base_dirs = { '/tmp' } })
      assert.are.equal('src/main.java', t.path)
      assert.are.equal(52, t.line)
      assert.are.equal(13, t.col)
    end)

    it('should report no line when none is present', function()
      local t = utils.resolve_target('src/main.java', { base_dirs = { '/tmp' } })
      assert.are.equal('src/main.java', t.path)
      assert.is_nil(t.line)
    end)

    it('should not treat a Windows drive letter as a line number', function()
      local t = utils.resolve_target('C:/tmp/a.md', { base_dirs = { '/tmp' } })
      assert.are.equal('C:/tmp/a.md', t.path)
      assert.is_nil(t.line)
    end)
  end)

  describe('anchors', function()
    it('should split a #anchor suffix and keep it separate from the path', function()
      local t = utils.resolve_target('notes.md#some-heading', { base_dirs = { '/tmp' } })
      assert.are.equal('notes.md', t.path)
      assert.are.equal('some-heading', t.anchor)
    end)
  end)

  describe('urls', function()
    it('should pass a URL through untouched and mark it as such', function()
      local t = utils.resolve_target('https://example.com/a?b=1', { base_dirs = { '/tmp' } })
      assert.is_true(t.is_url)
      assert.are.equal('https://example.com/a?b=1', t.path)
    end)
  end)

  describe('base directory resolution', function()
    local fixture, root

    before_each(function()
      fixture = vim.fn.tempname()
      root = fixture .. '/repo'
      vim.fn.mkdir(root .. '/migration/scripts', 'p')
      vim.fn.mkdir(root .. '/thoughts/reviews', 'p')
      vim.fn.writefile({ 'x' }, root .. '/migration/scripts/schema.sql')
      -- a same-named file next to the review doc, to prove precedence
      vim.fn.writefile({ 'y' }, root .. '/thoughts/reviews/local.md')
    end)

    after_each(function()
      vim.fn.delete(fixture, 'rf')
    end)

    it('should resolve a git-root-relative path when the buffer dir does not contain it', function()
      local t = utils.resolve_target('`migration/scripts/schema.sql:777`', {
        base_dirs = { root .. '/thoughts/reviews', root },
      })
      assert.are.equal(root .. '/migration/scripts/schema.sql', t.fullpath)
      assert.are.equal(777, t.line)
    end)

    it('should prefer the buffer directory over the git root when both match', function()
      local t = utils.resolve_target('local.md', {
        base_dirs = { root .. '/thoughts/reviews', root },
      })
      assert.are.equal(root .. '/thoughts/reviews/local.md', t.fullpath)
    end)

    it('should fall back to the first base dir for a file that does not exist yet', function()
      local t = utils.resolve_target('brand/new.md', {
        base_dirs = { root .. '/thoughts/reviews', root },
      })
      assert.are.equal(root .. '/thoughts/reviews/brand/new.md', t.fullpath)
    end)

    it('should leave an absolute path alone', function()
      local t = utils.resolve_target(root .. '/migration/scripts/schema.sql:777', {
        base_dirs = { '/nowhere' },
      })
      assert.are.equal(root .. '/migration/scripts/schema.sql', t.fullpath)
      assert.are.equal(777, t.line)
    end)

    it('should expand a ~ prefixed path', function()
      local t = utils.resolve_target('~/somefile.md', { base_dirs = { '/nowhere' } })
      assert.are.equal(vim.fn.expand('~') .. '/somefile.md', t.fullpath)
    end)
  end)

  describe('base_dirs_for', function()
    it('should list the buffer directory before the git root', function()
      local dirs = utils.base_dirs_for('/Users/x/repo/thoughts/reviews/r.md', '/Users/x/repo')
      assert.are.equal('/Users/x/repo/thoughts/reviews', dirs[1])
      assert.are.equal('/Users/x/repo', dirs[2])
    end)

    it('should tolerate a missing git root', function()
      local dirs = utils.base_dirs_for('/Users/x/loose/r.md', nil)
      assert.are.equal('/Users/x/loose', dirs[1])
    end)
  end)
end)
