local config_module = require 'notes.config'
local M = {}

local function build_filename(note_type, args)
  local filename_template = note_type.filename_template or '%y%m%d%H%M-%short_type%-%title%.md'
  local short_type = note_type.name:sub(1, 3)
  local title_parts = {}
  for i = 1, #args do
    title_parts[i] = string.lower(args[i]):gsub('[^a-zA-Z0-9]', '')
  end
  local title = table.concat(title_parts, '-')
  local pre_date = filename_template
    :gsub('%%title%%', title)
    :gsub('%%short_type%%', short_type)
    :gsub('%%y', os.date('%Y'):sub(3))
  return os.date(pre_date)
end

local function build_file_content(note_type, args, current_filepath)
  local result = {}
  if note_type.fields then
    local fields = vim.split(note_type.fields, ':', true)
    local now_date = os.date('%Y-%m-%d')
    local filepath_bits = vim.split(current_filepath, '/')
    local current_filename = filepath_bits[#filepath_bits]
    local specials = {
      title = table.concat(args, ' '),
      date = now_date,
      start_date = now_date,
      thread = current_filename,
    }
    table.insert(result, '---')
    for _, field in ipairs(fields) do
      local field_value = ''
      if specials[field] ~= nil then
        field_value = ' ' .. specials[field]
      end
      table.insert(result, field .. ':' .. field_value)
    end
    table.insert(result, '---')
  end
  if note_type.body then
    result = vim.list_extend(result, vim.split(note_type.body, '\n', true))
  end
  return result
end

local function create_note(config, args)
  for _, note_type in ipairs(config.note_types) do
    if note_type.name:sub(1, #args[1]) == args[1] then
      local title = vim.list_slice(args, 2)
      if #title == 0 then
        title = { 'untitled' }
      end
      local filename = note_type.location .. '/' .. build_filename(note_type, title)
      local current_filepath = vim.api.nvim_buf_get_name(vim.fn.bufnr())
      local filecontent = build_file_content(note_type, title, current_filepath)
      vim.cmd.e(filename)
      vim.api.nvim_buf_set_lines(vim.fn.bufnr(), 0, -1, false, filecontent)
      break
    end
  end
end

local function create_tags_page(config, note_types)
  local final_note_types = {}
  for _, item in pairs(note_types) do
    if item ~= 'tags' then
      table.insert(final_note_types, item)
    end
  end
  if #final_note_types == 0 then
    final_note_types = { 'zet' }
  end

  local files_by_tag = { untagged = {} }
  for _, file in pairs(config_module.list_note_files(config, final_note_types)) do
    local file_handle = io.open(file.filepath, 'r')
    if file_handle then
      local tags = config_module.extract_tags(file_handle:read('a'))
      file_handle:close()
      if #tags > 0 then
        for _, tag in pairs(tags) do
          if files_by_tag[tag] == nil then
            files_by_tag[tag] = {}
          end
          table.insert(files_by_tag[tag], file.filename)
        end
      else
        table.insert(files_by_tag.untagged, file.filename)
      end
    end
  end

  local tags = {}
  for tag in pairs(files_by_tag) do
    table.insert(tags, tag)
  end
  table.sort(tags, function(a, b)
    return #files_by_tag[a] > #files_by_tag[b]
  end)

  local content = {}
  for idx, tag in pairs(tags) do
    if idx ~= 1 then
      table.insert(content, '')
    end
    table.insert(content, '# ' .. tag .. ' (' .. #files_by_tag[tag] .. ')')
    for _, filename in pairs(files_by_tag[tag]) do
      table.insert(content, filename)
    end
  end

  vim.cmd 'enew'
  vim.b.notes_lsp_enable = true
  vim.bo.filetype = 'markdown'
  vim.api.nvim_buf_set_text(vim.fn.bufnr(), 0, 0, 0, 0, content)
  vim.o.modified = false
end

function M.setup(command_completions)
  vim.api.nvim_create_user_command('Nn', function(opts)
    if #opts.fargs < 1 then
      return
    end

    local data = config_module.load()
    if opts.fargs[1] == 'tags' then
      create_tags_page(data, opts.fargs)
    else
      create_note(data, opts.fargs)
    end
  end, { nargs = '+', complete = command_completions })
end

return M
