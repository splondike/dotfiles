-- Query Markdown notes using the notes plugin's shared configuration.
local config_module = require 'notes.config'
local markdown = require 'notes.markdown'
local notes_query

local function join_path(left, right)
    if left == "" or left == "." then
        return right
    end
    if right:sub(1, 1) == "/" then
        return right
    end
    return left:gsub("[/\\]+$", "") .. "/" .. right:gsub("^[/\\]+", "")
end

local function basename(path)
    return path:match("([^/\\]+)$") or path
end

-- Iterate the files found by the shared notes configuration module.
local function note_files(config)
    local files = config_module.list_note_files(config)
    local index = 0
    return function()
        while true do
            index = index + 1
            local file = files[index]
            if not file then
                return nil
            end
            if file.filename:match('%.md$') then
                return file.filepath, file.note_type
            end
        end
    end
end

local function read_file(path)
    local file, open_error = io.open(path, "rb")
    assert(file, "could not open " .. path .. ": " .. tostring(open_error))
    local source, read_error = file:read("*a")
    file:close()
    assert(source, "could not read " .. path .. ": " .. tostring(read_error))
    return source
end

local function body_source(source, basic)
    if not basic.frontmatter then
        return source
    end

    local opening_start = #(basic.bom or "") + 1
    local opening_end = source:find("\n", opening_start, true)
    assert(opening_end, "parsed frontmatter has no opening line ending")
    local _, closing_end = source:find("\n---\n", opening_end, true)
    assert(closing_end, "parsed frontmatter has no closing delimiter")
    return source:sub(closing_end + 1)
end

-- Build lazy tables from named loaders. Their string representation lists
-- available (not yet evaluated) properties, so print(object) acts as a small
-- discovery/help interface. A loader may itself return another lazy object.
local function lazy_object(loaders, fallback)
    local names = {}
    for name, loader in pairs(loaders) do
        assert(type(name) == "string" and type(loader) == "function",
            "lazy object entries must map string names to loader functions")
        names[#names + 1] = name
    end
    table.sort(names)

    local object, loaded = {}, {}
    return setmetatable(object, {
        __index = function(self, key)
            local loader = loaders[key]
            if loader then
                if loaded[key] then
                    return nil
                end
                local value = loader(self)
                loaded[key] = true
                if value ~= nil then
                    rawset(self, key, value)
                end
                return value
            end
            if fallback then
                return fallback[key]
            end
            return nil
        end,
        __tostring = function()
            return "lazy object (options: " .. table.concat(names, ", ") .. ")"
        end,
    })
end

-- Collect destinations from inline nodes already parsed by markdown.lua.
-- Query owns the semantic link view; Markdown owns inline syntax parsing.
local function links_in_blocks(blocks)
    local links = {}
    for _, block in ipairs(blocks) do
        for _, element in ipairs(block.inline_elements or {}) do
            if element.type == "link" then
                links[#links + 1] = {
                    label = element.text,
                    filename = element.destination,
                    line = element.line,
                    column = element.column,
                }
            end
        end
    end
    return links
end

local function list_item_metadata(inline_elements)
    local metadata = {}
    for _, element in ipairs(inline_elements) do
        local text = element.text or ""
        local cursor = 1
        while cursor <= #text do
            local start_at, key_end, key = text:find("([%w_]+):", cursor)
            if not start_at then
                break
            end

            local value_start = key_end + 1
            if text:sub(value_start, value_start) == '"' then
                local closing_quote = text:find('"', value_start + 1, true)
                local newline = text:find("[\r\n]", value_start + 1)
                if closing_quote and (not newline or closing_quote < newline) then
                    metadata[key] = text:sub(value_start + 1, closing_quote - 1)
                    cursor = closing_quote + 1
                else
                    cursor = key_end + 1
                end
            else
                local value = text:sub(value_start):match("^(%S+)")
                if value then
                    metadata[key] = value
                    cursor = value_start + #value
                else
                    cursor = value_start
                end
            end
        end
    end
    return metadata
end

local function parse_date(value)
    if type(value) ~= "string" then
        return nil
    end
    local year_text, month_text, day_text = value:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
    if not year_text then
        return nil
    end

    local year, month, day = tonumber(year_text), tonumber(month_text), tonumber(day_text)
    local ok, timestamp = pcall(os.time, { year = year, month = month, day = day })
    if not ok or not timestamp then
        return nil
    end
    local date_ok, normalized = pcall(os.date, "*t", timestamp)
    if not date_ok or type(normalized) ~= "table" or normalized.year ~= year
        or normalized.month ~= month or normalized.day ~= day then
        return nil
    end
    return timestamp
end

local function semantic_list_item(item)
    return lazy_object({
        inline_elements = function()
            return item.inline_elements or {}
        end,
        metadata = function(list_item)
            return list_item_metadata(list_item.inline_elements)
        end,
        tags = function(list_item)
            local tags = {}
            for _, element in ipairs(list_item.inline_elements) do
                if element.type == "text" then
                    for word in (element.text or ""):gmatch("%S+") do
                        local tag = word:match("^#(.+)$")
                        if tag then
                            tag = tag:gsub(",", "")
                            if tag ~= "" then
                                -- Add as both keyword and positional for convenience
                                tags[#tags + 1] = tag
                                tags[tag] = true
                            end
                        end
                    end
                end
            end
            return tags
        end,
        link = function(list_item)
            for _, element in ipairs(list_item.inline_elements) do
                if element.type == "link" then
                    return {
                        label = element.text,
                        filename = element.destination,
                        line = element.line,
                        column = element.column,
                    }
                end
            end
            return nil
        end,
        date = function()
            local date_text = (item.text or ""):match("^(%d%d%d%d%-%d%d%-%d%d)")
            return date_text and parse_date(date_text) or nil
        end,
    }, item)
end

local function list_items_in_blocks(blocks)
    local items = {}
    local function append_items(list)
        for _, item in ipairs(list) do
            items[#items + 1] = semantic_list_item(item)
            if item.children then
                append_items(item.children)
            end
        end
    end

    for _, block in ipairs(blocks) do
        if block.type == "list" then
            append_items(block.items)
        end
    end
    return items
end

-- Each section keeps the original parsed blocks beneath its heading as
-- content. Lower-level heading blocks remain in that content and are also
-- represented in the nested headings view.
local function heading_sections(blocks, level)
    local sections = setmetatable({}, {
        __index = function(items, label)
            if type(label) ~= "string" then
                return nil
            end
            for _, section in ipairs(items) do
                if section.label == label then
                    return section
                end
            end
            return nil
        end,
    })
    local index = 1
    while index <= #blocks do
        local heading = blocks[index]
        if heading.type ~= "heading" or heading.level ~= level then
            index = index + 1
        else
            local finish = index + 1
            while finish <= #blocks do
                local candidate = blocks[finish]
                if candidate.type == "heading" and candidate.level <= level then
                    break
                end
                finish = finish + 1
            end

            local content = {}
            for content_index = index + 1, finish - 1 do
                content[#content + 1] = blocks[content_index]
            end

            sections[#sections + 1] = lazy_object({
                label = function() return heading.text end,
                line = function() return heading.line end,
                column = function() return heading.column end,
                content = function() return content end,
                links = function()
                    return links_in_blocks(content)
                end,
                list_items = function()
                    return list_items_in_blocks(content)
                end,
                headings = function()
                    if level >= 2 then
                        return {}
                    end
                    return heading_sections(content, level + 1)
                end,
            })
            index = finish
        end
    end
    return sections
end

local function lazy_semantic(basic)
    return lazy_object({
        frontmatter = function()
            local fields = {}
            if basic.frontmatter then
                for _, pair in ipairs(basic.frontmatter.lines) do
                    fields[pair.key] = fields[pair.key] or {}
                    fields[pair.key][#fields[pair.key] + 1] = pair.value
                end
            end
            return fields
        end,
        title = function(semantic)
            local titles = semantic.frontmatter.title
            return titles and titles[1] or ""
        end,
        description = function(semantic)
            local descriptions = semantic.frontmatter.description
            if descriptions and descriptions[1] ~= nil then
                return descriptions[1]
            end

            local first_block = basic.body.blocks[1]
            if first_block and first_block.type == "paragraph" then
                return first_block.text
            end
            return ""
        end,
        tags = function(semantic)
            local tags = {}
            for _, value in ipairs(semantic.frontmatter.tags or {}) do
                for word in value:gmatch("%S+") do
                    word = word:gsub(",", ""):gsub("^#", "")
                    if word ~= "" then
                        -- Add as both keyword and positional for convenience
                        tags[#tags + 1] = word
                        tags[word] = true
                    end
                end
            end
            return tags
        end,
        headings = function()
            return heading_sections(basic.body.blocks, 1)
        end,
        links = function()
            return links_in_blocks(basic.body.blocks)
        end,
        list_items = function()
            return list_items_in_blocks(basic.body.blocks)
        end,
    })
end

local function parsed_note(source, basic)
    return {
        raw = body_source(source, basic),
        content = basic,
        semantic = lazy_semantic(basic),
    }
end

local function resolve_note_path(config, filename)
    assert(type(filename) == "string" and filename ~= "", "filename must be a non-empty string")
    if filename:find("[/\\\\]") then
        return filename
    end
    if not filename:match("%.md$") then
        filename = filename .. ".md"
    end

    local prefix = filename:match("^%d%d%d%d%d%d%d%d%d%d%-([A-Za-z][A-Za-z][A-Za-z])%-")
    assert(prefix, "filename must contain a timestamp and three-letter note type prefix: " .. filename)
    for _, note_type in ipairs(config.note_types or {}) do
        local configured_prefix = note_type.prefix
            or (type(note_type.name) == "string" and note_type.name:sub(1, 3))
        if configured_prefix and configured_prefix:lower() == prefix:lower() then
            return join_path(config.root or ".", join_path(note_type.location, filename))
        end
    end
    error("no configured note type matches filename prefix '" .. prefix .. "'", 2)
end

local function make_helper(path, config)
    local cached_files = {}
    return {
        -- Return { raw = body source, content = Markdown AST, semantic = lazy data }.
        -- With no argument, parse the current note; a bare filename is routed
        -- using its three-letter type prefix and config.
        parse = function(filename)
            local file_path = filename and resolve_note_path(config, filename) or path
            if cached_files[file_path] then
              return cached_files[file_path]
            end
            local source = read_file(file_path)
            local status, rtn = pcall(markdown.parse, source)
            if not status then
              error("Error parsing file " .. file_path .. ": " .. rtn)
            end
            local result = parsed_note(source, rtn)
            cached_files[file_path] = result
            return result
        end,

        filepath = function(filename)
            return filename and resolve_note_path(config, filename) or path
        end,

        parse_date = parse_date,

        -- Return the current local time shifted by calendar days. os.time
        -- normalizes the adjusted date and accounts for daylight-saving time.
        now = function(offset)
            offset = offset or {}
            local days = offset.days or 0
            local date = os.date("*t")
            date.day = date.day + days
            return os.time(date)
        end,
    }
end

local function filename_info(path, note_type_full)
    local filename = basename(path)
    local stem = filename:gsub("%.md$", "")
    local timestamp_text, _, title = stem:match("^(%d%d%d%d%d%d%d%d%d%d)%-([^-]+)%-(.+)$")
    assert(type(note_type_full) == "string", "each note type needs a name")
    local note_type = note_type_full:sub(1, 3)
    local timestamp
    if timestamp_text then
        local year = tonumber(timestamp_text:sub(1, 2))
        timestamp = os.time({
            year = 2000 + year,
            month = tonumber(timestamp_text:sub(3, 4)),
            day = tonumber(timestamp_text:sub(5, 6)),
            hour = tonumber(timestamp_text:sub(7, 8)),
            min = tonumber(timestamp_text:sub(9, 10)),
            sec = 0,
        })
    end
    return {
        filename = filename,
        timestamp = timestamp,
        note_type = note_type,
        note_type_full = note_type_full,
        title = title or stem,
    }
end

local function make_rows(config, options)
    options = options or {}
    assert(type(options) == "table", "query options must be a table")
    local select_fn = options.select or function(_, info)
        return info
    end
    assert(type(select_fn) == "function", "select must be a function")

    local rows = {}
    for path, note_type in note_files(config) do
        local info = filename_info(path, note_type)
        local helper = make_helper(path, config)
        local selected_value = select_fn(helper, info)
        if selected_value ~= nil then
            rows[#rows + 1] = selected_value
        end
    end
    return rows
end

local function sort_rows(rows, sort)
    if sort == nil then
      return
    else
      assert(type(sort) == "function", "sort must be a comparator function")
      table.sort(rows, sort)
      return
    end
end

-- options supports select(helper, filename_info), sort = field | comparator,
-- and format(matches). Select results are passed unchanged to format after
-- sorting; returning nil omits that note. The default selection returns each
-- note's filename_info table.
function notes_query(options)
    options = options or {}
    local config = config_module.load()
    local rows = make_rows(config, options)
    sort_rows(rows, options.sort)
    if options.format ~= nil then
        assert(type(options.format) == "function", "format must be a function")
        return options.format(rows)
    end
    return rows
end

return notes_query
