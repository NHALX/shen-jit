-- How the guide and the documents rendered with it reach site/template.html. Pandoc has no grammar
-- for Shen, so this marks what the page colours itself: a transcript's prompts and output, and
-- comments. It also gives each document's page its title, and points links at the pages.

-- The guide's level-two headings and the first link in each list item
-- are the section names and pages in the navigation on every page.
local PAGES, GROUPS = {}, {}
for line in io.lines('docs/guide.md') do
  local group = line:match('^## (.+)')
  local title, page = line:match('^%- %[(.-)%]%(([%w-]+)%.md%)')
  if group then
    GROUPS[#GROUPS + 1] = { label = group, pages = {} }
  elseif page then
    PAGES[page] = title
    table.insert(GROUPS[#GROUPS].pages, page)
  end
end

local REPOSITORY = 'https://github.com/tizoc/shen-jit/blob/main/'

local function escape(text)
  return (text:gsub('[&<>]', { ['&'] = '&amp;', ['<'] = '&lt;', ['>'] = '&gt;' }))
end

-- Render local documentation links offline and send source links to GitHub.
local app = PANDOC_STATE.input_files[1]:match('^example%-apps/([%w-]+)/README%.md$')
function Link(link)
  local path, fragment = link.target:match('^([^#]*)(#?.*)$')
  if path == '' then return nil end
  if path:sub(1, #REPOSITORY) == REPOSITORY then
    path = path:sub(#REPOSITORY + 1)
  elseif path:match('^%a[%w+.-]*:') then
    return nil
  elseif app then
    if path:sub(1, 6) == '../../' then
      path = path:sub(7)
    else
      path = 'example-apps/' .. app .. '/' .. path
    end
  elseif path:sub(1, 3) == '../' then
    path = path:sub(4)
  else
    path = 'docs/' .. path
  end
  local page = path:match('^docs/([%w-]+)%.md$')
  local example = path:match('^example%-apps/([%w-]+)/README%.md$')
  if example then
    link.target = 'app-' .. example .. '.html' .. fragment
  elseif page == 'guide' then
    link.target = 'index.html' .. fragment
  elseif page and PAGES[page] then
    link.target = page .. '.html' .. fragment
    local text = pandoc.utils.stringify(link.content)
    if text == page .. '.md' or text == path then
      link.content = { pandoc.Str(PAGES[page]) }
    end
  else
    link.target = REPOSITORY .. path .. fragment
  end
  return link
end

local function navigation(page)
  local html = {}
  for _, group in ipairs(GROUPS) do
    local items, open = {}, ''
    for _, slug in ipairs(group.pages) do
      local current = ''
      if slug == page then
        open = ' open'
        current = ' aria-current="page"'
      end
      table.insert(items, '<li><a href="' .. slug .. '.html"' .. current .. '>'
                   .. escape(PAGES[slug]) .. '</a></li>')
    end
    table.insert(html, '<details' .. open .. '><summary>' .. escape(group.label)
                 .. '</summary><ul>' .. table.concat(items) .. '</ul></details>')
  end
  return pandoc.MetaBlocks({pandoc.RawBlock('html', table.concat(html, '\n'))})
end

-- A document's first heading is its page's title, as the guide's already is. In the page, the
-- slash in the name is in the logo's colour.
local function with_slash(inlines)
  local out = pandoc.List()
  for _, inline in ipairs(inlines) do
    if inline.t == 'Str' and inline.text == 'Shen/JIT' then
      out:insert(pandoc.Str('Shen'))
      out:insert(pandoc.RawInline('html', '<i>/</i>'))
      out:insert(pandoc.Str('JIT'))
    else
      out:insert(inline)
    end
  end
  return out
end

function Pandoc(doc)
  local first = doc.blocks[1]
  if not doc.meta.title and first and first.t == 'Header' then
    doc.meta.title = pandoc.MetaInlines(first.content)
    doc.blocks:remove(1)
  end
  doc.meta.pagetitle = pandoc.utils.stringify(doc.meta.title)
  doc.meta.title = pandoc.MetaInlines(with_slash(doc.meta.title))
  doc.meta.navigation = navigation(pandoc.utils.stringify(doc.meta.page or ''))
  return doc
end

local function span(class, text)
  return '<span class="' .. class .. '">' .. escape(text) .. '</span>'
end

local function transcript(line)
  local prompt, rest = line:match('^(%(%d+[-+]%))(.*)$')
  if prompt then return span('p', prompt) .. escape(rest) end
  if line == '' then return '' end
  return span('o', line)
end

local function comments(pattern)
  return function(line)
    local code, comment = line:match('^(.-)(' .. pattern .. '.*)$')
    if code then return escape(code) .. span('c', comment) end
    return escape(line)
  end
end

local marks = {
  repl = transcript,
  sh = comments('%f[%S]#'),
  shen = comments('\\\\'),
}

function CodeBlock(block)
  local mark = marks[block.classes[1]] or escape
  local lines = {}
  for line in (block.text .. '\n'):gmatch('(.-)\n') do
    lines[#lines + 1] = mark(line)
  end
  return pandoc.RawBlock('html', '<pre><code>' .. table.concat(lines, '\n') .. '</code></pre>')
end

-- A wide table scrolls by itself, not the page.
function Table(wide)
  return pandoc.Div({ wide }, pandoc.Attr('', { 'wide' }))
end
