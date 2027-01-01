// High-level gopher client: browse, read, search, Gopher+ and bounded crawl.
module main

import encoding.base64
import regex.pcre
import strings

pub struct Client {
pub:
	policy Policy
	cache  ?Cache
}

pub struct ReadOptions {
pub:
	encoding             string // 'auto', 'utf8', 'latin1', 'base64'
	max_bytes            int
	strip_dot_terminator bool = true
}

pub struct FetchOptions {
pub:
	query                string
	encoding             string
	max_bytes            int
	strip_dot_terminator bool = true
	gopher_plus          bool
	fetch_view           bool
	use_cache            bool
	view                 string
}

pub struct ReadResult {
pub:
	url          string
	item_type    u8
	kind         string
	content_type string
	encoding     string
	body         string
	bytes        int
	truncated    bool
}

pub struct FetchResult {
pub mut:
	url       string
	item_type u8
	kind      string
	format    string // menu, text, binary, plus, terminal, error, search_required
	menu      ?Menu
	read      ?ReadResult
	plus      ?PlusResponse
	cso       ?CSOResult
	message   string
}

pub struct FindMatch {
pub:
	url       string
	item_type u8
	kind      string
	name      string
	depth     int
	snippet   string
}

pub struct FindResult {
pub:
	start_url     string
	pattern       string
	matches       []FindMatch
	visited       int
	truncated     bool
	skipped_hosts int
}

// select_plus_view picks a view from +VIEW: by 0-based index, selector, label
// or type character, defaulting to the first advertised view.
fn select_plus_view(views []MenuItem, choice string) MenuItem {
	c := choice.trim_space().to_lower()
	if c != '' {
		if is_all_digits(c) {
			idx := c.int()
			if idx >= 0 && idx < views.len {
				return views[idx]
			}
		}
		for v in views {
			if v.selector.to_lower() == c || v.name.to_lower() == c
				|| v.label.to_lower() == c || v.url.to_lower() == c
				|| [v.type_char].bytestr().to_lower() == c {
				return v
			}
		}
	}
	return views[0]
}

fn is_all_digits(s string) bool {
	if s.len == 0 {
		return false
	}
	for c in s.bytes() {
		if c < `0` || c > `9` {
			return false
		}
	}
	return true
}

// request_line builds the RFC 1436 request line for a target.
fn request_line(target GopherURL, plus bool, view string) string {
	mut s := target.selector
	if plus {
		if view != '' {
			return '${s}\t\$\t${view}\r\n'
		}
		return '${s}\t\$\r\n'
	}
	if target.item_type == `7` || target.item_type == `2` {
		return '${s}\t${target.query}\r\n'
	}
	return '${s}\r\n'
}

fn (c Client) limits() (int, int, int) {
	return c.policy.max_bytes, c.policy.max_menu_lines, c.policy.max_line_len
}

// read_terminated reads a dot-terminated menu or Gopher+ multi-block response.
fn (c Client) read_terminated(mut conn Conn, max_lines int, max_line_len int, stop_at_dot bool) !string {
	mut b := strings.Builder{}
	mut lines := 0
	mut in_block := false
	for {
		line := conn.read_line(max_line_len) or {
			conn.close()
			return err
		}
		if line.eof {
			break
		}
		lines++
		b.write_string(line.text)
		b.write_string('\r\n')
		if stop_at_dot {
			if line.text == '.' {
				break
			}
		} else {
			if line.text == '.' {
				if in_block {
					in_block = false
				} else {
					break
				}
			} else if line.text.len > 2 && line.text.starts_with('+') && line.text.ends_with(':') {
				in_block = true
			}
		}
		if lines >= max_lines {
			conn.close()
			return error('menu/Gopher+ response exceeded ${max_lines} lines')
		}
	}
	return b.str()
}

// fetch_menu opens a connection and parses a menu or Gopher+ response.
fn (c Client) fetch_menu(target GopherURL, plus bool, view string) !(Menu, PlusResponse) {
	mut conn := c.policy.dial_conn(target.host, target.port, target.scheme == 'gophers') or {
		return err
	}
	defer {
		conn.close()
	}
	conn.write_string(request_line(target, plus, view))!
	_, max_lines, max_line_len := c.limits()
	raw := c.read_terminated(mut conn, max_lines, max_line_len, !plus)!
	if plus {
		plus_res := parse_plus(raw, max_lines, target.host, target.port)!
		if plus_res.status == `!` {
			// Server does not support Gopher+: drop the status line and parse
			// the RFC 1436 response that follows it.
			lines := raw.split_into_lines()
			body := if lines.len > 1 { lines[1..].join('\r\n') + '\r\n' } else { '' }
			menu := parse_menu(body, target.host, target.port, max_lines)!
			return menu, plus_res
		}
		return Menu{}, plus_res
	}
	menu := parse_menu(raw, target.host, target.port, max_lines)!
	return menu, PlusResponse{}
}

// fetch_text opens a connection and reads an EOF-terminated text/binary body.
fn (c Client) fetch_text(target GopherURL, opts ReadOptions) !ReadResult {
	mut conn := c.policy.dial_conn(target.host, target.port, target.scheme == 'gophers') or {
		return err
	}
	defer {
		conn.close()
	}
	conn.write_string(request_line(target, false, ''))!
	mut max_bytes := opts.max_bytes
	if max_bytes <= 0 || max_bytes > c.policy.max_bytes {
		max_bytes = c.policy.max_bytes
	}
	data, n, truncated := conn.read_capped(max_bytes, opts.strip_dot_terminator)!
	kind := type_kind(target.item_type)
	mut encoding := opts.encoding
	if encoding == '' || encoding == 'auto' {
		encoding = if kind == 'binary' || kind == 'unknown' || kind == 'terminal' {
			'base64'
		} else {
			'utf8'
		}
	}
	mut body := ''
	mut mime := mime_for_type(target.item_type)
	if encoding == 'base64' {
		magic := detect_mime(data)
		if magic != '' {
			mime = magic
		}
		body = base64.encode(data.bytes())
	} else {
		decoded, charset := decode_charset(data, encoding)!
		body = decoded
		encoding = charset
		if mime.starts_with('text/') {
			mime += '; charset=${charset}'
		}
	}
	return ReadResult{
		url:          build_gopher_url(target.item_type, target.host, target.port, target.selector, target.query)
		item_type:    target.item_type
		kind:         kind
		content_type: mime
		encoding:     encoding
		body:         body
		bytes:        n
		truncated:    truncated
	}
}

// fetch resolves a gopher URL, optionally using the persistent disk cache.
pub fn (c Client) fetch(raw_url string, opts FetchOptions) !FetchResult {
	parsed := parse_gopher_url(raw_url)!
	key := build_gopher_url(parsed.item_type, parsed.host, parsed.port, parsed.selector, opts.query)
	if opts.use_cache {
		if cache := c.cache {
			if entry := cache.get(key) {
				return result_from_entry(entry)
			}
		}
	}
	res := c.fetch_uncached(raw_url, opts)!
	if opts.use_cache {
		if cache := c.cache {
			cache.put(entry_from_result(res)) or {}
		}
	}
	return res
}

// fetch_uncached performs the network request and dispatches by item type.
fn (c Client) fetch_uncached(raw_url string, opts FetchOptions) !FetchResult {
	o := opts
	mut target := parse_gopher_url(raw_url)!
	mut use_plus := o.gopher_plus
	if !use_plus && target.selector.ends_with('$') {
		// RFC 1436 / Gopher+: a trailing "$" in the selector requests Gopher+ data.
		target.selector = target.selector[..target.selector.len - 1]
		use_plus = true
	}
	if o.query != '' {
		target.query = o.query
	}
	canonical := build_gopher_url(target.item_type, target.host, target.port, target.selector, target.query)
	kind := type_kind(target.item_type)
	if use_plus {
		menu, plus := c.fetch_menu(target, true, o.view)!
		if o.fetch_view && plus.views.len > 0 {
			choice := select_plus_view(plus.views, o.view)
			inner := c.fetch(choice.url, FetchOptions{
				encoding:             o.encoding
				max_bytes:            o.max_bytes
				strip_dot_terminator: o.strip_dot_terminator
			}) or {
				return FetchResult{
					url:       canonical
					item_type: target.item_type
					kind:      kind
					format:    'plus'
					plus:      plus
					message:   'view fetch failed: ${err.msg()}'
				}
			}
			return FetchResult{
				url:       choice.url
				item_type: choice.type_char
				kind:      choice.kind
				format:    'plus_view'
				menu:      inner.menu
				read:      inner.read
				cso:       inner.cso
				plus:      plus
				message:   'Gopher+ view: ${choice.name} (${choice.type_char})'
			}
		}
		return FetchResult{
			url:       canonical
			item_type: target.item_type
			kind:      kind
			format:    'plus'
			menu:      menu
			plus:      plus
			message:   plus.message
		}
	}
	match kind {
		'directory', 'redundant' {
			menu, _ := c.fetch_menu(target, false, '')!
			return FetchResult{
				url:       canonical
				item_type: target.item_type
				kind:      kind
				format:    'menu'
				menu:      menu
			}
		}
		'search', 'phonebook' {
			if target.query == '' {
				return FetchResult{
					url:       canonical
					item_type: target.item_type
					kind:      kind
					format:    'search_required'
					message:   'type ${target.item_type} server requires a search query (use gopher_search or append ?query to the URL)'
				}
			}
			if kind == 'phonebook' {
				cso := c.cso_query(target.host, target.port, target.query)!
				return FetchResult{
					url:       canonical
					item_type: target.item_type
					kind:      kind
					format:    'cso'
					cso:       cso
				}
			}
			menu, _ := c.fetch_menu(target, false, '')!
			return FetchResult{
				url:       canonical
				item_type: target.item_type
				kind:      kind
				format:    'menu'
				menu:      menu
			}
		}
		'terminal' {
			return FetchResult{
				url:       canonical
				item_type: target.item_type
				kind:      kind
				format:    'terminal'
				message:   '${type_label(target.item_type)} service at ${target.host}:${target.port}; not a gopher data item, so no connection was made'
			}
		}
		'error' {
			return FetchResult{
				url:       canonical
				item_type: target.item_type
				kind:      kind
				format:    'error'
				message:   'gopher error item (type 3) at ${canonical}'
			}
		}
		else {
			read_opts := ReadOptions{
				encoding:             o.encoding
				max_bytes:            o.max_bytes
				strip_dot_terminator: o.strip_dot_terminator
			}
			res := c.fetch_text(target, read_opts)!
			format := if res.encoding == 'base64' { 'binary' } else { 'text' }
			return FetchResult{
				url:       canonical
				item_type: target.item_type
				kind:      kind
				format:    format
				read:      res
			}
		}
	}
}

// browse reads a directory menu at host:port/selector.
pub fn (c Client) browse(host string, port u16, selector string) !Menu {
	target := GopherURL{
		scheme:    'gopher'
		host:      host
		port:      port
		item_type: u8(`1`)
		selector:  selector
	}
	menu, _ := c.fetch_menu(target, false, '')!
	return menu
}

// search queries an RFC 1436 type-7 (or type-2 CSO) server.
pub fn (c Client) search(host string, port u16, selector string, query string, item_type u8) !Menu {
	if query == '' {
		return error('search query is required')
	}
	t := if item_type == `2` { item_type } else { u8(`7`) }
	target := GopherURL{
		scheme:    'gopher'
		host:      host
		port:      port
		item_type: t
		selector:  selector
		query:     query
	}
	menu, _ := c.fetch_menu(target, false, '')!
	return menu
}

// gopher_plus requests Gopher+ metadata/views for a URL.
pub fn (c Client) gopher_plus(raw_url string, view string) !PlusResponse {
	target := parse_gopher_url(raw_url)!
	_, plus := c.fetch_menu(target, true, view)!
	return plus
}

pub struct FindOptions {
pub:
	max_depth       int
	max_nodes       int
	max_bytes       int
	same_host       bool
	include_content bool
	regex           bool
	resume          bool
}

struct Matcher {
	pattern string
	re      ?&pcre.Regex
}

fn (m Matcher) matches(text string) bool {
	if re := m.re {
		return re.find(text) != none
	}
	return pattern_match(m.pattern, text)
}

fn build_matcher(pattern string, use_regex bool) !Matcher {
	if !use_regex {
		return Matcher{ pattern: pattern }
	}
	if pattern == '' {
		return error('regex pattern is required')
	}
	if pattern.len > 512 {
		return error('regex pattern exceeds 512 bytes')
	}
	re := pcre.compile(pattern)!
	return Matcher{
		pattern: pattern
		re:      &re
	}
}

// find performs a bounded breadth-first crawl from start_url, collecting menu
// entries whose title or URL matches pattern (substring, * glob, or regex when
// opts.regex is set). Visited URLs are deduplicated and terminal/search links
// are never dialed.
pub fn (c Client) find(start_url string, pattern string, opts FindOptions) !FindResult {
	matcher := build_matcher(pattern, opts.regex)!
	start := parse_gopher_url(start_url)!
	mut max_depth := opts.max_depth
	if max_depth <= 0 {
		max_depth = c.policy.max_depth
	}
	mut max_nodes := opts.max_nodes
	if max_nodes <= 0 || max_nodes > c.policy.max_nodes {
		max_nodes = c.policy.max_nodes
	}
	mut max_bytes := opts.max_bytes
	if max_bytes <= 0 {
		max_bytes = 16384
	}
	if max_bytes > c.policy.max_bytes {
		max_bytes = c.policy.max_bytes
	}
	mut matches := []FindMatch{}
	mut visited := map[string]bool{}
	mut queue := [FindNode{ url: start_url, depth: 0 }]
	mut head := 0
	if opts.resume {
		if cache := c.cache {
			if saved := cache.load_frontier(start_url) {
				queue = saved.queue.clone()
				matches = saved.matches.clone()
				for u in saved.visited {
					visited[canonical_key(u)] = true
				}
			}
		}
	}
	mut truncated := false
	mut skipped_hosts := 0
	for head < queue.len && visited.len < max_nodes {
		node := queue[head]
		head++
		key := canonical_key(node.url)
		if visited[key] {
			continue
		}
		visited[key] = true
		target := parse_gopher_url(node.url) or { continue }
		if opts.same_host
			&& (target.host.to_lower() != start.host.to_lower() || target.port != start.port) {
			skipped_hosts++
			continue
		}
		kind := type_kind(target.item_type)
		if kind == 'terminal' || kind == 'error' || kind == 'search' || kind == 'phonebook' || kind == 'info' {
			continue
		}
		fetch_opts := FetchOptions{
			max_bytes: max_bytes
			encoding:  'auto'
			use_cache: c.cache != none
		}
		res := c.fetch(node.url, fetch_opts) or { continue }
		mut matched := matcher.matches(node.url)
		mut snippet := ''
		if opts.include_content {
			if r := res.read {
				body := r.body
				if body.len > 240 {
					snippet = body[..240]
				} else {
					snippet = body
				}
				if matcher.matches(body) {
					matched = true
				}
			}
		}
		if m := res.menu {
			for item in m.items {
				if opts.same_host
					&& (item.host.to_lower() != start.host.to_lower() || item.port != start.port) {
					skipped_hosts++
					continue
				}
				if matcher.matches(item.name) || matcher.matches(item.url) {
					matches << FindMatch{
						url:       item.url
						item_type: item.type_char
						kind:      item.kind
						name:      item.name
						depth:     node.depth + 1
						snippet:   ''
					}
				}
				if node.depth < max_depth && can_expand(item, target, opts.same_host) {
					qkey := canonical_key(item.url)
					if !visited[qkey] {
						queue << FindNode{ url: item.url, depth: node.depth + 1 }
					}
				}
			}
		} else if matched {
			matches << FindMatch{
				url:       res.url
				item_type: res.item_type
				kind:      res.kind
				name:      res.url
				depth:     node.depth
				snippet:   snippet
			}
		}
	}
	if head < queue.len {
		truncated = true
	}
	if cache := c.cache {
		mut remaining := []FindNode{}
		if head < queue.len {
			remaining = queue[head..].clone()
		}
		cache.save_frontier(FindFrontier{
			start_url: start_url
			queue:     remaining
			visited:   visited.keys()
			matches:   matches
		}) or {}
	}
	return FindResult{
		start_url:     start_url
		pattern:       pattern
		matches:       matches
		visited:       visited.len
		truncated:     truncated
		skipped_hosts: skipped_hosts
	}
}

pub struct FindNode {
pub:
	url   string
	depth int
}

fn canonical_key(raw string) string {
	u := parse_gopher_url(raw) or { return raw.trim_space() }
	return build_gopher_url(u.item_type, u.host.to_lower(), u.port, u.selector, u.query)
}

fn can_expand(item MenuItem, parent GopherURL, same_host bool) bool {
	if item.kind != 'directory' && item.kind != 'redundant' {
		return false
	}
	if same_host
		&& (item.host.to_lower() != parent.host.to_lower() || item.port != parent.port) {
		return false
	}
	return true
}

// pattern_match matches a case-insensitive substring or * wildcard glob.
pub fn pattern_match(pattern string, text string) bool {
	if pattern == '' {
		return true
	}
	p := pattern.to_lower()
	t := text.to_lower()
	if !p.contains('*') {
		return t.contains(p)
	}
	parts := p.split('*')
	if parts.len == 0 {
		return true
	}
	mut pos := 0
	for i, part in parts {
		if part == '' {
			continue
		}
		idx := t.index_after(part, pos) or { return false }
		if i == 0 && idx != 0 {
			return false
		}
		pos = idx + part.len
	}
	if !p.ends_with('*') && !t.ends_with(parts[parts.len - 1]) {
		return false
	}
	return true
}
