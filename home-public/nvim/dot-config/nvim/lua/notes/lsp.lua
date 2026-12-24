local config_module = require 'notes.config'
local M = {}

function M.command_completions(arglead)
  if arglead:find(' ', 1, true) ~= nil then
    return {}
  end

  local config = config_module.load()
  local result = { 'tags' }
  for _, note_type in ipairs(config.note_types) do
    table.insert(result, note_type.name)
  end
  if #arglead > 0 then
    table.sort(result, function(a, _)
      return a:sub(1, #arglead) == arglead
    end)
  end
  return result
end

local function find_links(text)
  local results = {}
  local covered_ranges = {}
  local md_pattern = '%[(.-)%]%((.-)%)'
  local trace_pattern = '%d%d%d%d%d%d%d%d%d%d%-[a-z][a-z][a-z]%-[%w%-%.]*'

  local function is_covered(start_idx, end_idx)
    for _, range in ipairs(covered_ranges) do
      if not (end_idx < range.start_idx or start_idx > range.end_idx) then
        return true
      end
    end
    return false
  end

  local function mark_covered(start_idx, end_idx)
    table.insert(covered_ranges, { start_idx = start_idx, end_idx = end_idx })
  end

  local search_start = 1
  while true do
    local start_idx, end_idx, label, href = text:find(md_pattern, search_start)
    if not start_idx then
      break
    end
    table.insert(results, {
      start_idx = start_idx,
      end_idx = end_idx,
      label = label,
      href = href,
    })
    mark_covered(start_idx, end_idx)
    search_start = end_idx + 1
  end

  search_start = 1
  while true do
    local start_idx, end_idx = text:find(trace_pattern, search_start)
    if not start_idx then
      break
    end
    if not is_covered(start_idx, end_idx) then
      table.insert(results, {
        start_idx = start_idx,
        end_idx = end_idx,
        label = nil,
        href = text:sub(start_idx, end_idx),
      })
    end
    search_start = end_idx + 1
  end

  table.sort(results, function(a, b)
    return a.start_idx < b.start_idx
  end)
  return results
end

local function parse_note_filename(filename)
  local id_end = string.find(filename, '-')
  if id_end == nil then
    return { id = nil, note_type = nil, name = nil }
  end
  local type_end = string.find(filename, '-', id_end + 1)
  return {
    id = filename:sub(1, id_end - 1),
    note_type = filename:sub(id_end + 1, type_end - 1),
    name = filename:sub(type_end + 1):gsub('.md', ''),
  }
end

local function calculate_anchor_depth(text)
  local depth = 0
  local idx = 1
  local maxint = 9223372036854775807
  while true do
    local maybe_open = string.find(text, ']%(', idx) or maxint
    local maybe_close = string.find(text, '%)', idx) or maxint
    if maybe_open < maybe_close then
      depth = depth + 1
      idx = maybe_open + 2
    elseif maybe_close == maxint then
      break
    else
      depth = math.max(0, depth - 1)
      idx = maybe_close + 1
    end
  end
  return depth
end

local function calculate_tag_prefix(text)
  local idx = nil
  while true do
    local curr = string.find(text, '#', (idx or 0) + 1)
    if curr == nil then
      break
    end
    idx = curr
  end

  if idx == nil then
    return nil
  end

  local prefix = text:sub(idx)
  local space_prefix = idx == 1 or text:sub(idx - 1, idx - 1) == ' '
  if string.match(prefix, '#[%w_-]*$') and space_prefix then
    return prefix
  end
  return nil
end

function M.setup()
  local lsp_helper = require 'lsp_helper'
  lsp_helper.register_in_process_lsp('notes', {
    filetypes = { 'markdown' },
    root_dir = function(_, on_dir)
      -- Only enable the LSP in configured notes directories, or when explicitly enabled.
      if vim.b.notes_lsp_enable then
        on_dir(vim.fs.dirname(vim.g.NotesConfig))
        return
      end

      local config = config_module.load()
      local current_filepath = vim.api.nvim_buf_get_name(vim.fn.bufnr())
      local dirname = vim.fs.dirname(current_filepath)

      for _, basedir in pairs(config.basedirs) do
        if dirname == basedir then
          on_dir(vim.fs.dirname(vim.g.NotesConfig))
          return
        end
      end

      for _, note_type in pairs(config.note_types) do
        local location = note_type.location
        if current_filepath:sub(1, #location) == location then
          on_dir(vim.fs.dirname(vim.g.NotesConfig))
          return
        end
      end
    end,
    handlers = {
      definition = function(_, callback)
        local line = vim.fn.getline('.')
        local curpos = vim.fn.getcurpos()
        local hovered_link
        for _, match in ipairs(find_links(line)) do
          if match.start_idx <= curpos[3] and curpos[3] <= match.end_idx then
            hovered_link = match
            break
          end
        end
        if hovered_link == nil then
          return
        end

        local config = config_module.load()
        local file = io.open(hovered_link.href, 'r')
        local filepath
        if file then
          file:close()
          filepath = vim.fs.abspath(hovered_link.href)
        else
          local link_data = parse_note_filename(hovered_link.href)
          for _, note_file in pairs(config_module.list_note_files(config, { link_data.note_type })) do
            local filename_data = parse_note_filename(note_file.filename)
            if link_data.id == filename_data.id then
              filepath = note_file.filepath
            end
          end
        end

        if filepath then
          local file_uri = 'file://' .. filepath
          local range = {
            start = { line = 0, character = 0 },
            ['end'] = { line = 0, character = 0 },
          }
          callback(nil, { uri = file_uri, range = range })
        end
      end,
      references = function(_, callback)
        local query = require 'notes.query'
        local buffer_filename = vim.fs.basename(vim.api.nvim_buf_get_name(0))
        local buffer_id = string.sub(buffer_filename, 1, 11)
        local results = query({
          select = function(helper, info)
            local allowed_types = {
              zet=true,
              art=true,
              rec=true,
              per=true,
              doc=true
            }
            if not allowed_types[info.note_type] then
              return
            end

            local parsed = helper.parse(info.filename)
            local found = false
            for _, link in ipairs(parsed.semantic.links) do
              local filename_id = string.sub(link.filename, 1, 11)
              if filename_id == buffer_id then
                found = true
                break
              end
            end
            if found then
              return {
                uri = "file://" .. helper.filepath(info.filename),
                range = {
                  start = { line = 0, character = 0 },
                  ['end'] = { line = 0, character = 0 },
                }
              }
            end
          end
        })
        callback(nil, results)
      end,
      completion = function(_, callback)
        local curpos = vim.fn.getcurpos()[3]
        local truncated_line = vim.fn.getline('.'):sub(1, curpos - 1)
        local depth = calculate_anchor_depth(truncated_line)
        local maybe_tag = calculate_tag_prefix(truncated_line)

        if maybe_tag then
          local config = config_module.load()
          local result = {}
          for _, item in pairs(config.tags) do
            table.insert(result, { label = item })
          end
          callback(nil, result)
        elseif depth > 0 then
          local config = config_module.load()
          local result = {}
          for _, file in pairs(config_module.list_note_files(config)) do
            table.insert(result, { label = file.filename })
          end
          callback(nil, result)
        end
      end,
    },
  })
end

return M
