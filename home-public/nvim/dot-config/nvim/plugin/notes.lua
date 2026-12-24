local notes_lsp = require 'notes.lsp'
require('notes.create').setup(notes_lsp.command_completions)
notes_lsp.setup()

_G.NotebookGlobals = _G.NotebookGlobals or {}
_G.NotebookGlobals.notes_query = function(options)
  local query = require 'notes.query'
  return query(options)
end
