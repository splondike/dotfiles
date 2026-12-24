local notes_lsp = require 'notes.lsp'
require('notes.create').setup(notes_lsp.command_completions)
notes_lsp.setup()

-- Set up the notebook with useful helpers under the notes namespace

_G.NotebookGlobals = _G.NotebookGlobals or {}
_G.NotebookGlobals.notes = {
  query = function(options)
    local query = require 'notes.query'

    -- Do a sensible default thing for formatting
    if options.format == nil then
      options.format = function(rows)
        if #rows == 0 then
          return ""
        end
        if type(rows[1]) == "string" then
          return table.concat(rows, "\n")
        elseif type(rows[1]) == "table" then
          -- List of values
          local max_lengths = {}
          for _, row in ipairs(rows) do
            for idx=1,#rows[1] do
              local val = row[idx]
              if max_lengths[idx] == nil then
                max_lengths[idx] = #val
              elseif max_lengths[idx] < #val then
                max_lengths[idx] = #val
              end
            end
          end

          local result = {}
          for row_idx, row in ipairs(rows) do
            local rendered = ""
            for col_idx, col_val in ipairs(row) do
              rendered = rendered .. col_val
              if col_idx ~= #max_lengths then
                local spaces = (max_lengths[col_idx] - #col_val)
                if spaces > 0 then
                  for i=1,spaces do
                    rendered = rendered .. " "
                  end
                end
                rendered = rendered .. " "
              end
            end
            result[row_idx] = rendered
          end
          return table.concat(result, "\n")
        else
          return table.concat(rows, "\n")
        end
      end
    end

    return query(options)
  end,
  sort_alphabetical = function(left, right)
      if left == right then
          return false
      elseif left == nil then
          return true
      elseif right == nil then
          return false
      end
      if type(left) == "string" and type(right) == "string" then
          return left:lower() < right:lower()
      end
      return left < right
  end
}
