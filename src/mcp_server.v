// MCP server surface: tools, resource template and prompts for gopher holes.
module main

import metif12.gopher
import json2
import mcp
import strings

struct URLArgs {
	url                  string
	format               ?string
	max_bytes            ?int
	max_items            ?int
	encoding             ?string
	strip_dot_terminator ?bool
	gopher_plus          ?bool
	fetch_view           ?bool
	view                 ?string
}

struct BrowseArgs {
	host      string
	port      ?int
	selector  ?string
	format    ?string
	max_items ?int
}

struct ReadArgs {
	host                 string
	port                 ?int
	selector             ?string
	scheme               ?string
	encoding             ?string
	max_bytes            ?int
	strip_dot_terminator ?bool
	format               ?string
}

struct SearchArgs {
	host      string
	port      ?int
	selector  ?string
	query     string
	item_type ?int
	max_items ?int
	format    ?string
}

struct FindArgs {
	url             string
	pattern         string
	max_depth       ?int
	max_nodes       ?int
	same_host       ?bool
	include_content ?bool
	regex           ?bool
	resume          ?bool
	format          ?string
}

struct PlusArgs {
	url        string
	view       ?string
	fetch_view ?bool
	format     ?string
}

struct PromptURLArgs {
	url     string
	depth   ?int
	pattern ?string
}

struct FetchJSON {
pub mut:
	url          string
	item_type    string
	kind         string
	format       string
	message      string            @[omitempty]
	items        []gopher.MenuItem @[omitempty]
	body         string            @[omitempty]
	encoding     string            @[omitempty]
	content_type string            @[omitempty]
	bytes        int
	truncated    bool
	plus_status  string                @[omitempty]
	plus_message string                @[omitempty]
	blocks       []gopher.PlusBlock    @[omitempty]
	views        []gopher.MenuItem     @[omitempty]
	admin        map[string]string     @[omitempty]
	auth         []gopher.PlusAuth     @[omitempty]
	info_items   []gopher.PlusInfoItem @[omitempty]
	info_menu    []gopher.MenuItem     @[omitempty]
	cso          ?gopher.CSOResult     @[omitempty]
}

struct FindJSON {
	start_url     string
	pattern       string
	matches       []gopher.FindMatch
	visited       int
	truncated     bool
	skipped_hosts int
}

pub fn client_from_env() gopher.Client {
	p := gopher.policy_from_env()
	if p.cache_dir != '' {
		return gopher.Client{ policy: p, cache: gopher.Cache{ dir: p.cache_dir, ttl: p.cache_ttl_s } }
	}
	return gopher.Client{ policy: p }
}

fn tool_err(msg string) mcp.ToolResult {
	return mcp.ToolResult{
		content:  '[${mcp.text_content('gopher error: ${msg}')}]'
		is_error: true
	}
}

fn search_type_from(v int) u8 {
	if v == 7 || v == int(`7`) {
		return `7`
	}
	if v == 2 || v == int(`2`) {
		return `2`
	}
	return 0
}

fn port_from(arg ?int) u16 {
	p := arg or { 70 }
	if p < 1 || p > 65535 {
		return 0
	}
	return u16(p)
}

fn render_fetch(res gopher.FetchResult, format string, max_items int) string {
	if format == 'json' {
		mut out := FetchJSON{
			url:       res.url
			item_type: [res.item_type].bytestr()
			kind:      res.kind
			format:    res.format
		}
		if res.format == 'menu' {
			if m := res.menu {
				out.items = m.items
				if max_items > 0 && max_items < out.items.len {
					out.items = out.items[..max_items]
				}
				out.truncated = m.truncated || (max_items > 0 && m.items.len > max_items)
			}
		} else if r := res.read {
			out.body = r.body
			out.encoding = r.encoding
			out.content_type = r.content_type
			out.bytes = r.bytes
			out.truncated = r.truncated
			if res.format == 'plus_view' {
				out.message = res.message
				if p := res.plus {
					out.plus_status = [p.status].bytestr()
					out.plus_message = p.message
					out.views = p.views
				}
			}
		} else if cso := res.cso {
			out.cso = cso
		} else if p := res.plus {
			out.plus_status = [p.status].bytestr()
			out.plus_message = p.message
			out.blocks = p.blocks
			out.views = p.views
			out.admin = p.admin
			out.auth = p.auth
			out.info_items = p.info_items
			if im := p.info_menu {
				out.info_menu = im.items
			}
			out.truncated = p.truncated
			if res.format == 'plus_view' {
				out.message = res.message
			}
		} else {
			out.message = res.message
		}
		return json2.encode(out)
	}
	mut b := strings.Builder{}
	b.write_string('url: ${res.url}\n')
	b.write_string('type: ${int(res.item_type)} (${res.kind}) format: ${res.format}\n')
	if res.format == 'menu' {
		if m := res.menu {
			b.write_string('items: ${m.items.len}\n')
			b.write_string(gopher.render_menu(m, max_items, false))
		}
	} else if r := res.read {
		if res.format == 'plus_view' {
			b.write_string('${res.message}\n')
		}
		b.write_string('encoding: ${r.encoding} content-type: ${r.content_type} bytes: ${r.bytes}\n')
		if r.truncated {
			b.write_string('truncated at ${r.bytes} bytes\n')
		}
		b.write_string('---\n${r.body}\n')
	} else if cso := res.cso {
		b.write_string(cso.render())
	} else if p := res.plus {
		if res.format == 'plus_view' {
			b.write_string('${res.message}\n')
		}
		b.write_string('Gopher+ status: ${int(p.status)} (${[p.status].bytestr()})\t${p.message}\n')
		if p.views.len > 0 {
			b.write_string('views: ${p.views.len}\n')
			b.write_string(gopher.render_menu(gopher.Menu{ items: p.views }, 0, true))
		}
		if p.admin.len > 0 {
			b.write_string('admin:\n')
			mut keys := p.admin.keys()
			keys.sort()
			for k in keys {
				b.write_string('  ${k}: ${p.admin[k]}\n')
			}
		}
		for extra in p.admin_extra {
			b.write_string('  ${extra}\n')
		}
		if p.auth.len > 0 {
			b.write_string('auth:\n')
			for a in p.auth {
				b.write_string('  ${a.scheme}: ${a.details}\n')
			}
		}
		if p.info_items.len > 0 {
			b.write_string('+INFO: ${p.info_items.len} item(s)\n')
			for ii in p.info_items {
				b.write_string('  [${[ii.item.type_char].bytestr()}] ${ii.item.name} -> ${ii.item.url}\n')
				for k, v in ii.attrs {
					b.write_string('    attr ${k}: ${v}\n')
				}
				for sub in ii.blocks {
					b.write_string('    ${sub.name}\n')
					for line in sub.lines {
						b.write_string('      ${line}\n')
					}
				}
			}
		} else if im := p.info_menu {
			if im.items.len > 0 {
				b.write_string('+INFO: ${im.items.len} item(s)\n')
				b.write_string(gopher.render_menu(im, 0, false))
			}
		}
		if res.format != 'plus_view' {
			for blk in p.blocks {
				b.write_string('${blk.name}\n')
				for line in blk.lines {
					b.write_string('  ${line}\n')
				}
			}
		}
		if p.truncated {
			b.write_string('... (Gopher+ response truncated)\n')
		}
	} else {
		b.write_string('${res.message}\n')
	}
	return b.str()
}

fn fetch_tool(_ mcp.Context, arguments string) !mcp.ToolResult {
	args := json2.decode[URLArgs](arguments) or { return tool_err('invalid arguments: ${err.msg()}') }
	policy := gopher.policy_from_env()
	c := gopher.Client{ policy: policy }
	max_bytes := args.max_bytes or { 0 }
	if max_bytes < 0 {
		return tool_err('max_bytes must be >= 0')
	}
	fetch_view := args.fetch_view or { false }
	res := c.fetch(args.url, gopher.FetchOptions{
		encoding:             args.encoding or { 'auto' }
		max_bytes:            max_bytes
		strip_dot_terminator: args.strip_dot_terminator or { true }
		gopher_plus:          args.gopher_plus or { false } || fetch_view
		fetch_view:           fetch_view
		view:                 args.view or { '' }
	}) or { return tool_err(err.msg()) }
	return mcp.tool_text_result(render_fetch(res, args.format or { 'text' }, args.max_items or { 0 }))
}

fn browse_tool(_ mcp.Context, arguments string) !mcp.ToolResult {
	args := json2.decode[BrowseArgs](arguments) or { return tool_err('invalid arguments: ${err.msg()}') }
	if args.host == '' {
		return tool_err('host is required')
	}
	port := port_from(args.port)
	if port == 0 {
		return tool_err('port must be between 1 and 65535')
	}
	c := client_from_env()
	menu := c.browse(args.host, port, args.selector or { '' }) or { return tool_err(err.msg()) }
	if args.format or { 'text' } == 'json' {
		mut items := menu.items.clone()
		max_items := args.max_items or { 0 }
		if max_items > 0 && max_items < items.len {
			items = items[..max_items]
		}
		return mcp.tool_text_result(json2.encode(FetchJSON{
			url:       gopher.build_gopher_url(`1`, args.host, port, args.selector or { '' }, '')
			item_type: '1'
			kind:      'directory'
			format:    'menu'
			items:     items
			truncated: menu.truncated || (max_items > 0 && menu.items.len > max_items)
		}))
	}
	mut b := strings.Builder{}
	b.write_string('gopher://${args.host}:${port}/1${args.selector or { '' }} (${menu.items.len} items)\n')
	b.write_string(gopher.render_menu(menu, args.max_items or { 0 }, true))
	return mcp.tool_text_result(b.str())
}

fn read_tool(_ mcp.Context, arguments string) !mcp.ToolResult {
	args := json2.decode[ReadArgs](arguments) or { return tool_err('invalid arguments: ${err.msg()}') }
	if args.host == '' {
		return tool_err('host is required')
	}
	port := port_from(args.port)
	if port == 0 {
		return tool_err('port must be between 1 and 65535')
	}
	scheme := args.scheme or { 'gopher' }
	if scheme != 'gopher' && scheme != 'gophers' {
		return tool_err('scheme must be gopher or gophers')
	}
	selector := args.selector or { '' }
	mut url := gopher.build_gopher_url(`0`, args.host, port, selector, '')
	if scheme == 'gophers' {
		url = 'gophers://' + url['gopher://'.len..]
	}
	c := client_from_env()
	max_bytes := args.max_bytes or { 0 }
	if max_bytes < 0 {
		return tool_err('max_bytes must be >= 0')
	}
	res := c.fetch(url, gopher.FetchOptions{
		encoding:             args.encoding or { 'auto' }
		max_bytes:            max_bytes
		strip_dot_terminator: args.strip_dot_terminator or { true }
	}) or { return tool_err(err.msg()) }
	return mcp.tool_text_result(render_fetch(res, args.format or { 'text' }, 0))
}

fn search_tool(_ mcp.Context, arguments string) !mcp.ToolResult {
	args := json2.decode[SearchArgs](arguments) or { return tool_err('invalid arguments: ${err.msg()}') }
	if args.host == '' {
		return tool_err('host is required')
	}
	if args.query == '' {
		return tool_err('query is required')
	}
	port := port_from(args.port)
	if port == 0 {
		return tool_err('port must be between 1 and 65535')
	}
	item_type := search_type_from(args.item_type or { 7 })
	if item_type == 0 {
		return tool_err('search requires item_type 7 (search) or 2 (CSO phone book)')
	}
	c := client_from_env()
	if item_type == `2` {
		cso := c.cso_query(args.host, port, args.query) or { return tool_err(err.msg()) }
		if args.format or { 'text' } == 'json' {
			return mcp.tool_text_result(json2.encode(FetchJSON{
				url:       'gopher://${args.host}:${port}/2${args.selector or { '' }}?${args.query}'
				item_type: '2'
				kind:      'phonebook'
				format:    'cso'
				cso:       cso
			}))
		}
		return mcp.tool_text_result(cso.render())
	}
	menu := c.search(args.host, port, args.selector or { '' }, args.query, item_type) or {
		return tool_err(err.msg())
	}
	if args.format or { 'text' } == 'json' {
		mut items := menu.items.clone()
		max_items := args.max_items or { 0 }
		if max_items > 0 && max_items < items.len {
			items = items[..max_items]
		}
		return mcp.tool_text_result(json2.encode(FetchJSON{
			url:       gopher.build_gopher_url(item_type, args.host, port, args.selector or { '' }, args.query)
			item_type: [item_type].bytestr()
			kind:      gopher.type_kind(item_type)
			format:    'menu'
			items:     items
			truncated: menu.truncated || (max_items > 0 && menu.items.len > max_items)
		}))
	}
	mut b := strings.Builder{}
	b.write_string('search "${args.query}" at gopher://${args.host}:${port}/${item_type}${args.selector or { '' }} (${menu.items.len} results)\n')
	b.write_string(gopher.render_menu(menu, args.max_items or { 0 }, false))
	return mcp.tool_text_result(b.str())
}

fn find_tool(_ mcp.Context, arguments string) !mcp.ToolResult {
	args := json2.decode[FindArgs](arguments) or { return tool_err('invalid arguments: ${err.msg()}') }
	if args.url == '' {
		return tool_err('url is required')
	}
	if args.pattern == '' {
		return tool_err('pattern is required')
	}
	c := client_from_env()
	res := c.find(args.url, args.pattern, gopher.FindOptions{
		max_depth:       args.max_depth or { 0 }
		max_nodes:       args.max_nodes or { 0 }
		same_host:       args.same_host or { true }
		include_content: args.include_content or { false }
		regex:           args.regex or { false }
		resume:          args.resume or { false }
	}) or { return tool_err(err.msg()) }
	if args.format or { 'text' } == 'json' {
		return mcp.tool_text_result(json2.encode(FindJSON{
			start_url:     res.start_url
			pattern:       res.pattern
			matches:       res.matches
			visited:       res.visited
			truncated:     res.truncated
			skipped_hosts: res.skipped_hosts
		}))
	}
	return mcp.tool_text_result(render_find(res))
}

// render_find formats a crawl result as agent-readable text.
pub fn render_find(res gopher.FindResult) string {
	mut b := strings.Builder{}
	b.write_string('find "${res.pattern}" from ${res.start_url}: ${res.matches.len} match(es), ${res.visited} node(s) visited\n')
	for m in res.matches {
		b.write_string('- [${[m.item_type].bytestr()} ${m.kind}] d=${m.depth} ${m.name}\n  ${m.url}\n')
		if m.snippet != '' {
			b.write_string('  snippet: ${m.snippet}\n')
		}
	}
	if res.truncated {
		b.write_string('... (crawl limits reached)\n')
	}
	if res.skipped_hosts > 0 {
		b.write_string('skipped ${res.skipped_hosts} off-host link(s)\n')
	}
	return b.str()
}

fn info_tool(_ mcp.Context, arguments string) !mcp.ToolResult {
	args := json2.decode[PlusArgs](arguments) or { return tool_err('invalid arguments: ${err.msg()}') }
	if args.url == '' {
		return tool_err('url is required')
	}
	c := client_from_env()
	fetch_view := args.fetch_view or { false }
	res := c.fetch(args.url, gopher.FetchOptions{
		gopher_plus: true
		fetch_view:  fetch_view
		view:        args.view or { '' }
	}) or { return tool_err(err.msg()) }
	return mcp.tool_text_result(render_fetch(res, args.format or { 'text' }, 0))
}

fn cso_tool(_ mcp.Context, arguments string) !mcp.ToolResult {
	args := json2.decode[SearchArgs](arguments) or { return tool_err('invalid arguments: ${err.msg()}') }
	if args.host == '' || args.query == '' {
		return tool_err('host and query are required')
	}
	port := port_from(args.port)
	if port == 0 {
		return tool_err('port must be between 1 and 65535')
	}
	c := client_from_env()
	cso := c.cso_query(args.host, port, args.query) or { return tool_err(err.msg()) }
	if args.format or { 'text' } == 'json' {
		return mcp.tool_text_result(json2.encode(cso))
	}
	return mcp.tool_text_result(cso.render())
}

fn types_tool(_ mcp.Context, _ string) !mcp.ToolResult {
	mut b := strings.Builder{}
	b.write_string('RFC 1436 item types and how gopher-mcp handles them:\n')
	for ch in [
		`0`,
		`1`,
		`+`,
		`2`,
		`3`,
		`4`,
		`5`,
		`6`,
		`7`,
		`8`,
		`9`,
		`T`,
		`g`,
		`I`,
		`M`,
		`h`,
		`i`,
	] {
		b.write_string('  ${[u8(ch)].bytestr()}  ${gopher.type_label(ch)} -> ${kind_action(gopher.type_kind(ch))}\n')
	}
	b.write_string('\nAlso supports Gopher+ ("\\t$" requests, +VIEW:/+INFO:/+ADMIN:/+AUTH: blocks and view fetching), CSO phone books (type 2), gophers:// (TLS, default port 443), SOCKS5 routing, magic-byte MIME detection, and encodings utf8/latin1/cp1252/cp437/cp1251/koi8-r/iso-8859-2/cp037/base64.\n')
	b.write_string('Policy: ${gopher.policy_from_env().summary()}\n')
	return mcp.tool_text_result(b.str())
}

struct CacheArgs {
	action string
}

fn cache_tool(_ mcp.Context, arguments string) !mcp.ToolResult {
	args := json2.decode[CacheArgs](arguments) or { return tool_err('invalid arguments: ${err.msg()}') }
	c := client_from_env()
	cache := c.cache or {
		return tool_err('cache is disabled; set --cache-dir or GOPHER_MCP_CACHE_DIR')
	}
	action := if args.action == '' { 'stats' } else { args.action }
	match action {
		'stats' {
			count, bytes := cache.stats() or { return tool_err(err.msg()) }
			return mcp.tool_text_result('cache dir: ${cache.dir}\nentries: ${count}\nbytes: ${bytes}\nttl_s: ${cache.ttl}\n')
		}
		'clear' {
			cache.clear() or { return tool_err(err.msg()) }
			return mcp.tool_text_result('cache cleared: ${cache.dir}')
		}
		else {
			return tool_err('action must be stats or clear')
		}
	}
}

fn kind_action(kind string) string {
	return match kind {
		'text', 'html' { 'read as text (utf8/latin1/base64)' }
		'info' { 'informational menu text (not selectable)' }
		'directory', 'redundant' { 'browse as menu' }
		'search', 'phonebook' { 'query with gopher_search' }
		'binary' { 'read as base64 + MIME metadata' }
		'terminal' { 'link only, never dialed' }
		'error' { 'report error item' }
		else { 'read as base64' }
	}
}

fn gopher_resource(_ mcp.Context, uri string) !mcp.ReadResourceResult {
	c := client_from_env()
	res := c.fetch(uri, gopher.FetchOptions{ max_bytes: 131072 }) or {
		return mcp.ReadResourceResult{
			contents: [mcp.ResourceContents{
				uri:       uri
				mime_type: 'text/plain'
				text:      'gopher error: ${err.msg()}'
			}]
		}
	}
	if res.format == 'binary' {
		if r := res.read {
			return mcp.ReadResourceResult{
				contents: [mcp.ResourceContents{
					uri:       uri
					mime_type: r.content_type
					blob:      r.body
				}]
			}
		}
	}
	mut mime := 'text/plain'
	if r := res.read {
		mime = r.content_type
	}
	return mcp.ReadResourceResult{
		contents: [mcp.ResourceContents{
			uri:       uri
			mime_type: mime
			text:      render_fetch(res, 'text', 0)
		}]
	}
}

fn explore_prompt(_ mcp.Context, arguments string) !mcp.GetPromptResult {
	args := json2.decode[PromptURLArgs](arguments) or { PromptURLArgs{} }
	mut url := args.url
	if url == '' {
		url = 'gopher://gopher.floodgap.com/1'
	}
	depth := args.depth or { 2 }
	text := 'Explore the gopher hole starting at ${url} with at most depth ${depth}. ' +
		'Use gopher_browse for directories, gopher_read for text files, ' +
		'gopher_search for type-7 search servers, and gopher_find to locate topics. ' +
		'Summarize the structure and the most useful documents with their gopher:// URLs.'
	return mcp.GetPromptResult{ messages: [mcp.prompt_text_message('user', text)] }
}

fn find_prompt(_ mcp.Context, arguments string) !mcp.GetPromptResult {
	args := json2.decode[PromptURLArgs](arguments) or { PromptURLArgs{} }
	mut url := args.url
	if url == '' {
		url = 'gopher://gopher.floodgap.com/1'
	}
	pattern := args.pattern or { '' }
	text := 'Search the gopher hole at ${url} for "${pattern}" using gopher_find, ' +
		'then gopher_read the most relevant results and report their gopher:// URLs.'
	return mcp.GetPromptResult{ messages: [mcp.prompt_text_message('user', text)] }
}

// register_tools attaches every gopher tool, resource template and prompt.
pub fn register_tools(mut server mcp.Server) ! {
	server.add_tool(mcp.Tool{
		name:         'gopher_fetch'
		description:  'Fetch any gopher:// or gophers:// URL: dispatches by item type (menu, text, binary base64, search, CSO).'
		input_schema: '{"type":"object","properties":{"url":{"type":"string"},"format":{"type":"string","enum":["text","json"]},"max_bytes":{"type":"integer"},"max_items":{"type":"integer"},"encoding":{"type":"string","enum":["auto","utf8","latin1","cp1252","cp437","cp1251","koi8-r","iso-8859-2","cp037","base64"]},"strip_dot_terminator":{"type":"boolean"},"gopher_plus":{"type":"boolean"},"fetch_view":{"type":"boolean"},"view":{"type":"string"}},"required":["url"]}'
	}, fetch_tool)!
	server.add_tool(mcp.Tool{
		name:         'gopher_browse'
		description:  'Browse an RFC 1436 directory menu at host:port/selector and list items with gopher:// URLs.'
		input_schema: '{"type":"object","properties":{"host":{"type":"string"},"port":{"type":"integer"},"selector":{"type":"string"},"max_items":{"type":"integer"},"format":{"type":"string","enum":["text","json"]}},"required":["host"]}'
	}, browse_tool)!
	server.add_tool(mcp.Tool{
		name:         'gopher_read'
		description:  'Read a gopher text or binary file at host:port/selector with byte limits and encoding control. Selector is sent verbatim (RFC 1436); prefer gopher_fetch with the full gopher:// URL from a menu to avoid type-prefix ambiguity.'
		input_schema: '{"type":"object","properties":{"host":{"type":"string"},"port":{"type":"integer"},"selector":{"type":"string"},"scheme":{"type":"string","enum":["gopher","gophers"]},"encoding":{"type":"string","enum":["auto","utf8","latin1","cp1252","cp437","cp1251","koi8-r","iso-8859-2","cp037","base64"]},"max_bytes":{"type":"integer"},"strip_dot_terminator":{"type":"boolean"},"format":{"type":"string","enum":["text","json"]}},"required":["host"]}'
	}, read_tool)!
	server.add_tool(mcp.Tool{
		name:         'gopher_search'
		description:  'Query an RFC 1436 type-7 search server (or type-2 CSO phone book) and return the result menu.'
		input_schema: '{"type":"object","properties":{"host":{"type":"string"},"port":{"type":"integer"},"selector":{"type":"string"},"query":{"type":"string"},"item_type":{"type":"integer"},"max_items":{"type":"integer"},"format":{"type":"string","enum":["text","json"]}},"required":["host","query"]}'
	}, search_tool)!
	server.add_tool(mcp.Tool{
		name:         'gopher_find'
		description:  'Bounded breadth-first crawl of a gopher hole, matching titles/URLs (substring, * glob or regex) and optionally file contents.'
		input_schema: '{"type":"object","properties":{"url":{"type":"string"},"pattern":{"type":"string"},"max_depth":{"type":"integer"},"max_nodes":{"type":"integer"},"same_host":{"type":"boolean"},"include_content":{"type":"boolean"},"regex":{"type":"boolean"},"resume":{"type":"boolean"},"format":{"type":"string","enum":["text","json"]}},"required":["url","pattern"]}'
	}, find_tool)!
	server.add_tool(mcp.Tool{
		name:         'gopher_info'
		description:  'Request Gopher+ item description (+VIEW:, +INFO:, +ADMIN:, +AUTH: blocks); optionally fetch a selected view content.'
		input_schema: '{"type":"object","properties":{"url":{"type":"string"},"view":{"type":"string"},"fetch_view":{"type":"boolean"},"format":{"type":"string","enum":["text","json"]}},"required":["url"]}'
	}, info_tool)!
	server.add_tool(mcp.Tool{
		name:         'gopher_cso'
		description:  'Query an RFC 1436 type-2 CSO phone book (Bucktooth buphd or classic ph) and return structured entries.'
		input_schema: '{"type":"object","properties":{"host":{"type":"string"},"port":{"type":"integer"},"query":{"type":"string"},"format":{"type":"string","enum":["text","json"]}},"required":["host","query"]}'
	}, cso_tool)!
	server.add_tool(mcp.Tool{
		name:         'gopher_cache'
		description:  'Inspect or clear the persistent crawl cache (--cache-dir).'
		input_schema: '{"type":"object","properties":{"action":{"type":"string","enum":["stats","clear"]}},"required":[]}'
	}, cache_tool)!
	server.add_tool(mcp.Tool{
		name:         'gopher_types'
		description:  'Reference of all RFC 1436 item types, Gopher+/TLS support and current network policy limits.'
		input_schema: '{"type":"object","properties":{}}'
	}, types_tool)!
	server.add_resource_template_handler(mcp.ResourceTemplate{
		uri_template: 'gopher://{host}/{+selector}'
		name:         'Gopher resource'
		description:  'Read a gopher:// resource (menu, text or binary) through MCP resources/read'
		mime_type:    'text/plain'
	}, gopher_resource)!
	server.add_prompt(mcp.Prompt{
		name:        'explore-hole'
		description: 'Explore a gopher hole from a starting URL'
		arguments:   [
			mcp.PromptArgument{ name: 'url', description: 'Starting gopher:// URL', required: true },
			mcp.PromptArgument{ name: 'depth', description: 'Maximum directory depth', required: false },
		]
	}, explore_prompt)!
	server.add_prompt(mcp.Prompt{
		name:        'find-in-hole'
		description: 'Search a gopher hole for a pattern and read matching documents'
		arguments:   [
			mcp.PromptArgument{ name: 'url', description: 'Starting gopher:// URL', required: true },
			mcp.PromptArgument{ name: 'pattern', description: 'Substring or * glob to look for', required: true },
		]
	}, find_prompt)!
}
