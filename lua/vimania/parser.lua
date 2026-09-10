-- Link parsing and pattern matching for vimania.nvim
-- Lua port of mdnav.py and pattern.py functionality

local M = {}
local utils = require('vimania.utils')

-- Patterns for different link types (converted from Python regex to Lua patterns)
local patterns = {
  -- Basic URL pattern
  url = 'https?://[%w%.%-_~:/?#%[%]@!%$&\'%(%)%*%+,;=%%]+',
  
  -- Markdown link pattern [text](url)
  md_link = '%[([^%]]*)%]%(([^%)]+)%)',
  
  -- Reference link pattern [text][ref] or [text][]
  ref_link = '%[([^%]]*)%]%[([^%]]*)%]',
  
  -- Reference definition pattern [ref]: url
  ref_def = '^%s*%[([^%]]*)%]:%s*(.+)$',
  
  -- Internal link pattern #heading
  internal_link = '#[%w%s%-_]+',
  
  -- Heading pattern for anchor matching
  heading = '^#+%s*(.+)$',
  
  -- Attribute list pattern {: #id}
  attr_list = '{:%s*#([%w%-_]+)%s*[^}]*}'
}

-- State
local state = {
  config = {}
}

-- Setup function
function M.setup(config)
  state.config = config or {}
end

-- Parse the current line to extract URI under cursor
-- Equivalent to parse_line from mdnav.py
function M.parse_line_at_cursor()
  local cursor_pos = utils.get_cursor_pos()
  local lines = utils.get_buffer_lines()
  
  if cursor_pos.row >= #lines then
    return nil
  end
  
  local line = lines[cursor_pos.row + 1] -- Convert back to 1-indexed for line access
  local column = cursor_pos.col
  
  utils.log('DEBUG', string.format('Parsing line: %s (row: %d, col: %d)', line, cursor_pos.row, column))
  
  -- Try different parsing methods in order of priority
  
  -- 1. Check for markdown link first (highest priority)
  local md_link = M.parse_markdown_link_at_cursor(line, column, lines)
  utils.log('DEBUG', 'parse_markdown_link_at_cursor returned: ' .. tostring(md_link))
  if md_link then
    utils.log('DEBUG', 'Found markdown link: ' .. md_link)
    return md_link
  end
  
  -- 2. Check for standalone URL under cursor (only if not in markdown link)
  local url = M.check_url_at_cursor(line, column)
  if url then
    utils.log('DEBUG', 'Found standalone URL: ' .. url)
    return url
  end
  
  -- 3. Check for reference definition
  local ref_link = M.check_reference_definition(line)
  if ref_link then
    utils.log('DEBUG', 'Found reference definition: ' .. ref_link)
    return ref_link
  end
  
  -- 4. Check for file path
  local file_path = M.check_file_path_at_cursor(line, column)
  utils.log('DEBUG', 'check_file_path_at_cursor returned: ' .. tostring(file_path))
  if file_path then
    utils.log('DEBUG', 'Found file path: ' .. file_path)
    return file_path
  end

  utils.log('DEBUG', 'No link found at cursor position - all parsing methods failed')
  return nil
end

-- Check if cursor is on a standalone URL (not in markdown links)
function M.check_url_at_cursor(line, column)
  -- Find all URLs in the line
  local start_pos = 1
  while true do
    local url_start, url_end = line:find(patterns.url, start_pos)
    if not url_start then
      break
    end
    
    -- Check if cursor is within this URL
    if url_start - 1 <= column and column < url_end then
      local url = line:sub(url_start, url_end)
      -- Only return standalone URLs (markdown links are handled separately)
      if not M.is_part_of_markdown_link(line, url_start) then
        return vim.trim(url)
      end
    end
    
    start_pos = url_end + 1
  end
  
  return nil
end

-- Check if a URL position is part of a markdown link
function M.is_part_of_markdown_link(line, url_start)
  -- Check if there's a ')' after the URL, indicating it's in a markdown link
  local after_url = line:sub(url_start)
  return after_url:match('^[^%)]*%)') ~= nil
end

-- Check for reference definition [ref]: url
function M.check_reference_definition(line)
  local ref, link = line:match(patterns.ref_def)
  if ref and link then
    return vim.trim(link)
  end
  return nil
end

-- Does this whitespace-delimited word plausibly name a file?
-- Without this the fallback claimed every bare word ('plain', 'for'), which both
-- masked real misses and hijacked cursor positions that belong to other parsers.
local function looks_like_path(word)
  -- ignore wrapping delimiters and a :line[:col] suffix while judging the shape
  local s = word:gsub('^[`"\'<%(%[]+', ''):gsub('[`"\'>%)%],;.]+$', '')
  s = s:gsub(':%d+:%d+$', ''):gsub(':%d+$', '')

  if s == '' then
    return false
  end

  return s:find('/', 1, true) ~= nil -- a path separator
    or s:match('^~') ~= nil -- home-relative
    or s:match('^%$') ~= nil -- variable-expanded
    or s:match('%.[%w_]+$') ~= nil -- a file extension
end

-- Check for file path under cursor
function M.check_file_path_at_cursor(line, column)
  if column >= #line then
    return nil
  end
  
  -- Skip if cursor is on whitespace
  local char = line:sub(column + 1, column + 1)
  if char:match('%s') then
    return nil
  end
  
  -- Find word boundaries around cursor
  local start_pos = column + 1
  local end_pos = column + 1
  
  -- Find start of path
  while start_pos > 1 do
    local c = line:sub(start_pos - 1, start_pos - 1)
    if c:match('%s') then
      break
    end
    start_pos = start_pos - 1
  end
  
  -- Find end of path
  while end_pos <= #line do
    local c = line:sub(end_pos, end_pos)
    if c:match('%s') then
      break
    end
    end_pos = end_pos + 1
  end
  
  local potential_path = line:sub(start_pos, end_pos - 1)

  -- Validate it looks like a path (basic validation)
  if potential_path and #potential_path > 0 then
    -- Skip if it contains characters that suggest it's not a file path
    local invalid_chars = '[*?|!]'
    if not potential_path:match(invalid_chars) and looks_like_path(potential_path) then
      return potential_path
    end
  end

  return nil
end

-- Index of the delimiter that closes the one at `open_pos`, honouring nesting.
-- Lua patterns cannot express balanced pairs, so this is done by depth counting -
-- without it, '[Text with [nested] brackets](url)' terminates at the inner ']'.
local function find_matching(line, open_pos, open_ch, close_ch)
  local depth = 0

  for i = open_pos, #line do
    local ch = line:sub(i, i)
    if ch == open_ch then
      depth = depth + 1
    elseif ch == close_ch then
      depth = depth - 1
      if depth == 0 then
        return i
      end
    end
  end

  return nil
end

-- All markdown links on a line, as { start, finish, kind, text, target|ref }.
-- `finish` is the link's own last character, never the end of the line.
local function scan_links(line)
  local links = {}
  local pos = 1

  while true do
    local bracket_start = line:find('%[', pos)
    if not bracket_start then
      break
    end

    local bracket_end = find_matching(line, bracket_start, '[', ']')
    if not bracket_end then
      break
    end

    local following = line:sub(bracket_end + 1, bracket_end + 1)
    local text = line:sub(bracket_start + 1, bracket_end - 1)

    if following == '(' then
      local paren_end = find_matching(line, bracket_end + 1, '(', ')')
      if paren_end then
        links[#links + 1] = {
          start = bracket_start,
          finish = paren_end,
          kind = 'inline',
          text = text,
          target = line:sub(bracket_end + 2, paren_end - 1),
        }
        pos = paren_end + 1
      else
        pos = bracket_start + 1
      end
    elseif following == '[' then
      local ref_end = find_matching(line, bracket_end + 1, '[', ']')
      if ref_end then
        links[#links + 1] = {
          start = bracket_start,
          finish = ref_end,
          kind = 'ref',
          text = text,
          ref = line:sub(bracket_end + 2, ref_end - 1),
        }
        pos = ref_end + 1
      else
        pos = bracket_start + 1
      end
    else
      pos = bracket_start + 1
    end
  end

  return links
end

-- The link containing the cursor, or nil when the cursor sits between links.
function M.find_link_at_cursor(line, column)
  local cursor_1_indexed = column + 1

  for _, link in ipairs(scan_links(line)) do
    if link.start <= cursor_1_indexed and cursor_1_indexed <= link.finish then
      return link
    end
  end

  return nil
end

-- Parse markdown link at cursor position
function M.parse_markdown_link_at_cursor(line, column, all_lines)
  local link = M.find_link_at_cursor(line, column)

  if not link then
    utils.log('DEBUG', 'No link found at cursor, returning nil')
    return nil
  end

  -- Direct link [text](url)
  if link.kind == 'inline' then
    utils.log('DEBUG', 'Returning direct_link: ' .. link.target)
    return vim.trim(link.target)
  end

  -- Reference link [text][ref] or [text][], the latter using the text as label
  local ref_name = link.ref
  if ref_name == '' then
    ref_name = link.text
  end

  return M.find_reference_definition(ref_name, all_lines)
end

-- Text of the link under the cursor, plus the cursor's 1-based offset within it.
-- Returns nil when the cursor is outside every link on the line: the previous
-- implementation walked back to the nearest '[' and returned the rest of the
-- line, which silently attributed text between two links to the first one.
function M.select_from_start_of_link(line, cursor_pos)
  local link = M.find_link_at_cursor(line, cursor_pos)

  if not link then
    return nil, cursor_pos
  end

  local cursor_1_indexed = cursor_pos + 1
  local link_text = line:sub(link.start, link.finish)
  local rel_column = cursor_1_indexed - link.start + 1

  utils.log('DEBUG', string.format(
    'Found markdown link at cursor - start: %d, cursor: %d, finish: %d',
    link.start, cursor_1_indexed, link.finish
  ))

  return link_text, rel_column
end

-- Find reference definition in all buffer lines
function M.find_reference_definition(ref_name, lines)
  if not ref_name or ref_name == '' then
    return nil
  end
  
  -- Create pattern to match reference definition
  local pattern = '^%s*%[' .. vim.pesc(ref_name) .. '%]:%s*(.+)$'
  
  for _, line in ipairs(lines) do
    local link = line:match(pattern)
    if link then
      return vim.trim(link)
    end
  end
  
  return nil
end

-- Find next link in the buffer
function M.find_next_link()
  local cursor_pos = vim.api.nvim_win_get_cursor(0)
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  
  -- Search from current position onwards
  for row = cursor_pos[1], #lines do
    local line = lines[row]
    local search_from = (row == cursor_pos[1]) and cursor_pos[2] + 1 or 1
    
    -- Look for markdown links
    local link_start = line:find('%[.-%]%b()', search_from)
    if not link_start then
      link_start = line:find('%[.-%]%b[]', search_from)
    end
    
    if link_start then
      vim.api.nvim_win_set_cursor(0, { row, link_start - 1 })
      return
    end
  end
  
  utils.log('INFO', 'No more links found')
end

-- Find previous link in the buffer
function M.find_prev_link()
  local cursor_pos = vim.api.nvim_win_get_cursor(0)
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  
  -- Search backwards from current position
  for row = cursor_pos[1], 1, -1 do
    local line = lines[row]
    local search_to = (row == cursor_pos[1]) and cursor_pos[2] or #line
    
    -- Find all links in the line and take the last one before cursor
    local last_match = nil
    local start_pos = 1
    
    while start_pos <= search_to do
      local link_start = line:find('%[.-%]%b()', start_pos)
      if not link_start then
        link_start = line:find('%[.-%]%b[]', start_pos)
      end
      
      if link_start and link_start < search_to then
        last_match = link_start
        start_pos = link_start + 1
      else
        break
      end
    end
    
    if last_match then
      vim.api.nvim_win_set_cursor(0, { row, last_match - 1 })
      return
    end
  end
  
  utils.log('INFO', 'No previous links found')
end

return M