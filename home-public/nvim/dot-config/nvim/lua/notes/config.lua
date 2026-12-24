local M = {}

local function tbl_concat(t1, t2)
  for i = 1, #t2 do
    t1[#t1 + 1] = t2[i]
  end
  return t1
end

-- Given a base path (dir or filename), load a relative file.
local function load_relative_file(base_path, relative_file)
  local function path_join(a, b)
    if a == '' then return b end
    if b == '' then return a end
    if string.sub(b, 1, 1) == '/' or string.sub(b, 1, 1) == '\\' then
      return b
    end
    if string.sub(a, -1) ~= '/' and string.sub(a, -1) ~= '\\' then
      a = a .. '/'
    end
    return a .. b
  end

  local function is_absolute(path)
    return path ~= nil and (string.sub(path, 1, 1) == '/' or string.sub(path, 1, 1) == '\\')
  end

  local function dir_of(path)
    if path == nil or path == '' then return '' end
    for i = #path, 1, -1 do
      local char = string.sub(path, i, i)
      if char == '/' or char == '\\' then
        return string.sub(path, 1, i - 1)
      end
    end
    return ''
  end

  local target_path
  if is_absolute(relative_file) then
    target_path = relative_file
  else
    local use_base_as_dir = false
    if base_path ~= nil and base_path ~= '' then
      local last = string.sub(base_path, -1, -1)
      use_base_as_dir = last == '/' or last == '\\'
    end
    if use_base_as_dir then
      target_path = path_join(base_path, relative_file)
    else
      target_path = path_join(dir_of(base_path), relative_file)
    end
  end

  local file = io.open(target_path, 'r')
  if not file then
    return nil
  end
  local content = file:read('*a')
  file:close()
  return content
end

function M.load()
  local config_files = { vim.g.NotesConfig }
  local result = { note_types = {}, basedirs = {}, tags = {} }
  local temp_tags = {}

  while #config_files > 0 do
    local config_file = table.remove(config_files, 1)
    local basedir = vim.fs.dirname(config_file)
    table.insert(result.basedirs, basedir)

    local file = io.open(config_file, 'r')
    if not file then
      return result
    end

    local data = vim.fn.json_decode(vim.trim(file:read('a')))
    file:close()

    for _, note_type in ipairs(data.note_types) do
      note_type.location = basedir .. '/' .. note_type.location
      table.insert(result.note_types, note_type)
    end

    for _, tag_file in ipairs(data.tag_files or {}) do
      local content = load_relative_file(config_file, tag_file)
      if content then
        for line in (content .. '\n'):gmatch('(.-)\r?\n') do
          temp_tags[line] = true
        end
      end
    end

    config_files = tbl_concat(config_files, data.includes or {})
  end

  for tag in pairs(temp_tags) do
    table.insert(result.tags, tag)
  end
  return result
end

function M.list_note_files(config, included_prefixes)
  local result = {}
  for _, note_type in pairs(config.note_types) do
    local matches = true
    if included_prefixes then
      matches = false
      for _, prefix in pairs(included_prefixes) do
        if note_type.name:sub(1, #prefix) == prefix then
          matches = true
          break
        end
      end
    end

    if matches then
      local dir = vim.uv.fs_opendir(note_type.location)
      if dir then
        while true do
          local entries = vim.uv.fs_readdir(dir)
          if entries == nil then
            break
          end
          for _, entry in pairs(entries) do
            if entry.type == 'file' then
              table.insert(result, {
                filename = entry.name,
                filepath = note_type.location .. '/' .. entry.name,
                note_type = note_type.name,
              })
            end
          end
        end
        vim.uv.fs_closedir(dir)
      end
    end
  end
  return result
end

local function find_tags(text)
  local results = {}
  local search_start = 1
  while true do
    local start_idx, end_idx = text:find(' #[A-Za-z0-9_-]+', search_start)
    if not start_idx then
      break
    end
    table.insert(results, {
      start_idx = start_idx + 1,
      end_idx = end_idx,
      label = text:sub(start_idx + 1, end_idx),
    })
    search_start = end_idx + 1
  end
  table.sort(results, function(a, b)
    return a.start_idx < b.start_idx
  end)
  return results
end

function M.extract_tags(text)
  local result = {}
  for _, item in pairs(find_tags(text)) do
    table.insert(result, item.label)
  end
  return result
end

return M
