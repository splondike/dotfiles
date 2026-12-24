-- Lossless parser for Markdown with simple, line-oriented frontmatter and
-- block-level body structure. This intentionally does not interpret YAML.
local markdown = {}

local BOM = "\239\187\191"
local INDENT_WIDTH = 4

local function read_line(source, start)
    local stop = source:find("[\r\n]", start)
    if not stop then
        return source:sub(start), "", #source + 1
    end
    local last = stop
    if source:sub(stop, stop + 1) == "\r\n" then
        last = stop + 1
    end
    return source:sub(start, stop - 1), source:sub(stop, last), last + 1
end

local function split_lines(source)
    local lines = {}
    local pos = 1
    while pos <= #source do
        local text, eol, next_pos = read_line(source, pos)
        lines[#lines + 1] = { text = text, eol = eol }
        pos = next_pos
    end
    return lines
end

local function is_delimiter(line)
    return line == "---"
end

local function parse_fence(line)
    local indent = line:match("^( *)")
    if #indent > 3 then
        return nil
    end
    local marker = line:sub(#indent + 1, #indent + 1)
    if marker ~= "`" and marker ~= "~" then
        return nil
    end

    local finish = #indent + 1
    while line:sub(finish, finish) == marker do
        finish = finish + 1
    end
    local length = finish - #indent - 1
    if length < 3 then
        return nil
    end
    if marker == "`" and line:sub(finish):find("`", 1, true) then
        return nil
    end
    return marker, length
end

local function is_fence_close(line, marker, length)
    local indent = line:match("^( *)")
    if #indent > 3 then
        return false
    end
    local finish = #indent + 1
    while line:sub(finish, finish) == marker do
        finish = finish + 1
    end
    if finish - #indent - 1 < length then
        return false
    end
    return line:sub(finish):match("^[ \t]*$") ~= nil
end

local function parse_heading(line)
    local marker, spacing, text = line:match("^(#+)([ \t]+)(.*)$")
    if marker and #marker <= 6 then
        return {
            type = "heading",
            level = #marker,
            text = text,
            text_column = #marker + #spacing,
        }
    end
end

local function position_at(text, offset, line, column)
    local index = 1
    while index < offset do
        local char = text:sub(index, index)
        if char == "\r" then
            line = line + 1
            column = 0
            if text:sub(index + 1, index + 1) == "\n" then
                index = index + 1
            end
        elseif char == "\n" then
            line = line + 1
            column = 0
        else
            column = column + 1
        end
        index = index + 1
    end
    return line, column
end

local function parse_inline_elements(text, start_line, start_column)
    local elements = {}
    local function add_text(value, offset)
        if value ~= "" then
            local line, column = position_at(text, offset, start_line, start_column)
            elements[#elements + 1] = {
                type = "text",
                text = value,
                line = line,
                column = column,
            }
        end
    end

    local segment_start, cursor = 1, 1
    while cursor <= #text do
        local opening = text:find("[", cursor, true)
        if not opening then
            break
        end

        local separator = text:find("](", opening + 1, true)
        if not separator then
            cursor = opening + 1
        else
            local target_start = separator + 2
            local index, depth, target_end, close_paren = target_start, 0
            while index <= #text do
                local char = text:sub(index, index)
                if char == "\\" then
                    index = index + 2
                elseif char == "(" then
                    depth = depth + 1
                    index = index + 1
                elseif char == ")" then
                    if depth == 0 then
                        target_end, close_paren = index - 1, index
                        break
                    end
                    depth = depth - 1
                    index = index + 1
                elseif char:match("%s") and depth == 0 then
                    target_end = index - 1
                    close_paren = text:find(")", index, true)
                    break
                else
                    index = index + 1
                end
            end

            if target_end and close_paren then
                add_text(text:sub(segment_start, opening - 1), segment_start)
                local destination = text:sub(target_start, target_end)
                if destination:sub(1, 1) == "<" and destination:sub(-1) == ">" then
                    destination = destination:sub(2, -2)
                end
                local line, column = position_at(text, opening, start_line, start_column)
                elements[#elements + 1] = {
                    type = "link",
                    text = text:sub(opening + 1, separator - 1),
                    destination = destination,
                    line = line,
                    column = column,
                }
                segment_start = close_paren + 1
                cursor = segment_start
            else
                cursor = opening + 1
            end
        end
    end

    add_text(text:sub(segment_start), segment_start)
    if #elements == 0 then
        local line, column = position_at(text, 1, start_line, start_column)
        elements[1] = { type = "text", text = text, line = line, column = column }
    end
    return elements
end

local function parse_list_item(line, line_number)
    local indent, rest = line:match("^( *)(.*)$")
    local marker, gap, text = rest:match("^([-+*])([ \t]+)(.*)$")
    local ordered = false
    if not marker then
        marker, gap, text = rest:match("^(%d+%.)([ \t]+)(.*)$")
        ordered = marker ~= nil
    end
    if not marker then
        return nil
    end
    return {
        text = text,
        ordered = ordered,
        line = line_number,
        column = #indent,
        inline_elements = parse_inline_elements(text, line_number, #indent + #marker + #gap),
    }, math.floor(#indent / INDENT_WIDTH)
end

local function is_blank(line)
    return line:match("^[ \t]*$") ~= nil
end

local function parse_body(source, start_line)
    start_line = start_line or 0
    local source_lines = split_lines(source)
    local blocks, pending = {}, ""
    local i = 1

    while i <= #source_lines do
        local current = source_lines[i]
        if is_blank(current.text) then
            pending = pending .. current.text .. current.eol
            i = i + 1
        else
            local block = {
                before = pending,
                line = start_line + i - 1,
                column = 0,
            }
            pending = ""
            local fence, fence_length = parse_fence(current.text)
            local heading = parse_heading(current.text)
            local list_item = parse_list_item(current.text, start_line + i - 1)

            if fence then
                block.type = "code"
                block.column = #(current.text:match("^( *)"))
                block.text = current.text .. current.eol
                i = i + 1
                while i <= #source_lines do
                    current = source_lines[i]
                    block.text = block.text .. current.text .. current.eol
                    i = i + 1
                    if is_fence_close(current.text, fence, fence_length) then
                        break
                    end
                end
            elseif heading then
                block.type = heading.type
                block.level = heading.level
                block.text = heading.text
                block.eol = current.eol
                block.inline_elements = parse_inline_elements(heading.text, block.line, heading.text_column)
                i = i + 1
            elseif list_item then
                block.type = "list"
                block.column = list_item.column
                block.items = {}
                local last_at_level = {}
                while i <= #source_lines do
                    local item, level = parse_list_item(source_lines[i].text, start_line + i - 1)
                    if not item then
                        break
                    end
                    local destination
                    if level == 0 then
                        destination = block.items
                    else
                        local parent = last_at_level[level - 1]
                        if not parent then
                            error("list indentation skips a nesting level", 2)
                        end
                        parent.children = parent.children or {}
                        destination = parent.children
                    end
                    destination[#destination + 1] = item
                    last_at_level[level] = item
                    for deeper = level + 1, #last_at_level do
                        last_at_level[deeper] = nil
                    end
                    i = i + 1
                end
                block.inline_elements = {}
                local function append_item_elements(items)
                    for _, item in ipairs(items) do
                        for _, element in ipairs(item.inline_elements) do
                            block.inline_elements[#block.inline_elements + 1] = element
                        end
                        if item.children then
                            append_item_elements(item.children)
                        end
                    end
                end
                append_item_elements(block.items)
            else
                block.type = "paragraph"
                block.text = ""
                while i <= #source_lines do
                    current = source_lines[i]
                    if is_blank(current.text)
                        or parse_heading(current.text)
                        or parse_list_item(current.text, start_line + i - 1)
                    then
                        break
                    end
                    block.text = block.text .. current.text .. current.eol
                    i = i + 1
                end
                block.inline_elements = parse_inline_elements(block.text, block.line, 0)
            end
            blocks[#blocks + 1] = block
        end
    end

    return { blocks = blocks, trailing = pending }
end

-- Takes source text, not a path or handle. Frontmatter entries are an ordered
-- list of key/value pairs, retaining duplicate keys. Frontmatter is assumed
-- to use LF, exact --- delimiters, and one space before nonempty values.
-- Body blocks are headings, paragraphs, lists (nested every four spaces), and
-- fenced code blocks retained as opaque source text.
function markdown.parse(source)
    local bom = source:sub(1, #BOM) == BOM and BOM or ""
    local start = #bom + 1
    local line, eol, pos = read_line(source, start)
    if not is_delimiter(line) or eol ~= "\n" then
        return { body = parse_body(source) }
    end

    local lines = {}
    local line_number = 1
    while pos <= #source do
        line, eol, pos = read_line(source, pos)
        if is_delimiter(line) then
            if eol ~= "\n" then
                return { body = parse_body(source) }
            end
            return {
                bom = bom,
                frontmatter = { lines = lines, line = 0, column = 0 },
                body = parse_body(source:sub(pos), select(2, source:sub(1, pos - 1):gsub("\n", ""))),
            }
        end

        local key, remainder = line:match("^([A-Za-z0-9_][A-Za-z0-9_.-]*):(.*)$")
        if not key then
            error("invalid frontmatter key/value line: " .. line, 2)
        end
        local value = remainder:sub(1, 1) == " " and remainder:sub(2) or remainder
        lines[#lines + 1] = { key = key, value = value, line = line_number, column = 0 }
        line_number = line_number + 1
    end

    -- An unmatched opening marker could just be a Markdown horizontal rule.
    return { body = parse_body(source) }
end

local function render_list(items, chunks, level)
    local indent = string.rep(" ", level * INDENT_WIDTH)
    local ordered_index, previous_ordered = 0, false
    for _, item in ipairs(items) do
        local marker
        if item.ordered then
            ordered_index = previous_ordered and ordered_index + 1 or 1
            marker = ordered_index .. ". "
        else
            marker = "- "
        end
        chunks[#chunks + 1] = indent .. marker .. item.text .. "\n"
        if item.children then
            render_list(item.children, chunks, level + 1)
        end
        previous_ordered = item.ordered
    end
end

local function render_body(body)
    local chunks = {}
    for _, block in ipairs(body.blocks) do
        chunks[#chunks + 1] = block.before
        if block.type == "heading" then
            chunks[#chunks + 1] = string.rep("#", block.level) .. " " .. block.text .. block.eol
        elseif block.type == "paragraph" or block.type == "code" then
            chunks[#chunks + 1] = block.text
        elseif block.type == "list" then
            render_list(block.items, chunks, 0)
        else
            error("unknown body block type: " .. tostring(block.type), 2)
        end
    end
    chunks[#chunks + 1] = body.trailing
    return table.concat(chunks)
end

function markdown.render(document)
    local body = render_body(document.body)
    local frontmatter = document.frontmatter
    if not frontmatter then
        return body
    end

    local chunks = { document.bom or "", "---\n" }
    for _, pair in ipairs(frontmatter.lines) do
        chunks[#chunks + 1] = pair.key .. ":" .. (pair.value == "" and "" or " " .. pair.value) .. "\n"
    end
    chunks[#chunks + 1] = "---\n"
    chunks[#chunks + 1] = body
    return table.concat(chunks)
end

return markdown
