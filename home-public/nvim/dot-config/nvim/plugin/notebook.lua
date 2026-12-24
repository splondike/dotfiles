local function find_code_section(lines)
  local opening = lines[1]
  local language
  if opening == '```' or opening == '```lua' then
    language = 'lua'
  elseif opening == '```python' then
    language = 'python'
  elseif opening == '```sh' then
    language = 'sh'
  else
    return nil, nil, nil, 'first line must be ``` or a supported code fence (lua, python, sh)'
  end

  for i = 2, #lines do
    if lines[i]:find('```', 1, true) then
      return 1, i, language
    end
  end
  return nil, nil, nil, 'closing ``` not found'
end

vim.api.nvim_create_user_command('NotebookRun', function()
  local buf = vim.api.nvim_get_current_buf()
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local start_line, closing_line, language, section_error = find_code_section(lines)
  if not start_line then
    vim.notify('NotebookRun: ' .. section_error, vim.log.levels.ERROR)
    return
  end

  local code = {}
  for i = start_line + 1, closing_line - 1 do
    code[#code + 1] = lines[i]
  end

  local chunk_name = vim.api.nvim_buf_get_name(buf)
  if chunk_name == '' then
    chunk_name = 'notebook'
  end

  local result
  local replace_output = false
  local execution_error
  local ok, err = xpcall(function()
    if language == 'lua' then
      local chunk, load_err = loadstring(table.concat(code, '\n'), '@' .. chunk_name)
      if not chunk then
        error(load_err, 0)
      end

      local env = setmetatable({}, { __index = _G })
      local notebook_globals = _G.NotebookGlobals or {}
      if type(notebook_globals) ~= 'table' then
        error('_G.NotebookGlobals must be a table', 0)
      end
      for name, value in pairs(notebook_globals) do
        env[name] = value
      end
      setfenv(chunk, env)
      result = chunk()
      replace_output = result ~= nil
      if replace_output then
        result = tostring(result)
      end
    else
      local command = language == 'python' and 'python3' or 'sh'
      local process = vim.system({ command }, {
        stdin = table.concat(code, '\n'),
        text = true,
      }):wait()
      result = process.stdout or ''
      replace_output = true
      if process.code ~= 0 then
        execution_error = process.stderr ~= '' and process.stderr
          or (command .. ' exited with code ' .. process.code)
      end
    end
  end, debug.traceback)

  if not ok then
    vim.notify(err, vim.log.levels.ERROR)
  else
    if replace_output then
      local result_lines = result == '' and {} or vim.split(result, '\n', { plain = true })
      vim.api.nvim_buf_set_lines(buf, closing_line, -1, false, result_lines)
    end
    if execution_error then
      vim.notify(execution_error, vim.log.levels.ERROR)
    end
  end
end, {})

vim.api.nvim_create_user_command('NotebookClear', function()
  local buf = vim.api.nvim_get_current_buf()
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local start_line, closing_line, _, section_error = find_code_section(lines)
  if not start_line then
    vim.notify('NotebookClear: ' .. section_error, vim.log.levels.ERROR)
    return
  end

  vim.api.nvim_buf_set_lines(buf, closing_line, -1, false, {})
end, {})

_G.NotebookFoldExpr = function(lnum)
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  local start_line, closing_line = find_code_section(lines)
  if not start_line or lnum > closing_line then
    return 0
  elseif lnum == start_line then
    return '>1'
  elseif lnum == closing_line then
    return '<1'
  end
  return 1
end
