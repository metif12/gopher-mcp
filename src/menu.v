// RFC 1436 menu line parsing, item-type metadata and Gopher+ block parsing.
module main

import strconv
import strings

pub struct MenuItem {
pub:
	type_char u8
	kind      string
	label     string
	name      string
	selector  string
	host      string
	port      u16
	url       string
	extra     string
}

pub struct Menu {
pub:
	items     []MenuItem
	truncated bool
}

// type_kind returns a coarse handling category for an RFC 1436 item type.
pub fn type_kind(ch u8) string {
	return match ch {
		`0` { 'text' }
		`1` { 'directory' }
		`+` { 'redundant' }
		`2` { 'phonebook' }
		`3` { 'error' }
		`7` { 'search' }
		`8`, `T` { 'terminal' }
		`h` { 'html' }
		`i` { 'info' }
		`4`, `5`, `6`, `9`, `g`, `I`, `M` { 'binary' }
		else { 'unknown' }
	}
}

// type_label returns a short human-readable name for an RFC 1436 item type.
pub fn type_label(ch u8) string {
	return match ch {
		`0` { 'Text file' }
		`1` { 'Directory' }
		`+` { 'Redundant server' }
		`2` { 'CSO phone book' }
		`3` { 'Error' }
		`4` { 'BinHex' }
		`5` { 'DOS binary' }
		`6` { 'UNIX uuencoded' }
		`7` { 'Search server' }
		`8` { 'Telnet' }
		`9` { 'Binary file' }
		`T` { 'TN3270' }
		`g` { 'GIF' }
		`I` { 'Image' }
		`M` { 'MIME' }
		`h` { 'HTML' }
		`i` { 'Informational text' }
		else { 'Unknown (type ${int(ch)})' }
	}
}

// mime_for_type returns an approximate MIME type for binary item types.
pub fn mime_for_type(ch u8) string {
	return match ch {
		`0` { 'text/plain' }
		`h` { 'text/html' }
		`i` { 'text/plain' }
		`4` { 'application/mac-binhex40' }
		`5`, `9` { 'application/octet-stream' }
		`6` { 'text/plain' }
		`g` { 'image/gif' }
		`I` { 'application/octet-stream' }
		`M` { 'application/octet-stream' }
		else { 'application/octet-stream' }
	}
}

// unstuff_dot reverses RFC 1436 dot-stuffing for menu and block lines.
pub fn unstuff_dot(line string) string {
	if line.starts_with('..') {
		return line[1..]
	}
	return line
}

// parse_menu_line parses one RFC 1436 directory entry, inheriting the serving
// host and port when the entry omits them.
pub fn parse_menu_line(line string, base_host string, base_port u16) ?MenuItem {
	clean := unstuff_dot(line)
	if clean.trim_space() == '' {
		return none
	}
	fields := clean.split('\t')
	if fields.len < 2 || fields[0].len == 0 {
		return none
	}
	ch := fields[0].bytes()[0]
	name := unstuff_dot(fields[0][1..])
	selector := fields[1]
	mut host := base_host
	mut port := base_port
	if fields.len >= 3 && fields[2] != '' {
		host = fields[2]
	}
	if fields.len >= 4 && fields[3] != '' {
		port = u16(strconv.parse_uint(fields[3], 10, 16) or { base_port })
	}
	mut extra := ''
	if fields.len > 4 {
		extra = fields[4..].join('\t')
	}
	return MenuItem{
		type_char: ch
		kind:      type_kind(ch)
		label:     type_label(ch)
		name:      name
		selector:  selector
		host:      host
		port:      port
		url:       build_gopher_url(ch, host, port, selector, '')
		extra:     extra
	}
}

// parse_menu parses a dot-terminated RFC 1436 directory listing. Lines that
// omit host or port inherit the host and port of the server that sent them.
pub fn parse_menu(data string, base_host string, base_port u16, max_lines int) !Menu {
	mut items := []MenuItem{}
	mut count := 0
	mut terminated := false
	for line in data.split_into_lines() {
		if line == '.' {
			terminated = true
			break
		}
		count++
		if count > max_lines {
			return Menu{ items: items, truncated: true }
		}
		if item := parse_menu_line(line, base_host, base_port) {
			items << item
		}
	}
	return Menu{
		items:     items
		truncated: !terminated
	}
}

pub struct PlusBlock {
pub:
	name string
pub mut:
	lines []string
}

pub struct PlusAuth {
pub:
	scheme  string
	details string
	raw     string
}

pub struct PlusInfoItem {
pub:
	item  MenuItem
	attrs map[string]string
pub mut:
	blocks []PlusBlock
}

pub struct PlusResponse {
pub:
	status      u8
	message     string
	blocks      []PlusBlock
	views       []MenuItem
	admin       map[string]string
	admin_extra []string
	auth        []PlusAuth
	auth_raw    []string
	info_items  []PlusInfoItem
	info_menu   ?Menu
	truncated   bool
}

// parse_plus parses a Gopher+ response: a status line ("+\tOK", "-\t...",
// "!\t...") followed by named "+BLOCK:" sections ending with ".\r\n".
pub fn parse_plus(data string, max_lines int, base_host string, base_port u16) !PlusResponse {
	lines := data.split_into_lines()
	if lines.len == 0 {
		return error('empty Gopher+ response')
	}
	first := lines[0]
	mut status := u8(`!`)
	mut message := ''
	if first.len > 0 {
		status = first.bytes()[0]
		tab_idx := first.index('\t') or { -1 }
		if tab_idx >= 0 {
			message = first[tab_idx + 1..]
		} else {
			message = first[1..]
		}
	}
	mut blocks := []PlusBlock{}
	mut cur := PlusBlock{}
	mut in_block := false
	mut count := 0
	mut truncated := false
	for line in lines[1..] {
		count++
		if count > max_lines {
			truncated = true
			break
		}
		if !in_block {
			if line == '.' {
				break
			}
			if line.len > 2 && line.starts_with('+') && line.ends_with(':') {
				cur = PlusBlock{ name: line }
				in_block = true
			}
			continue
		}
		if line == '.' {
			blocks << cur
			in_block = false
			continue
		}
		cur.lines << unstuff_dot(line)
	}
	if in_block {
		blocks << cur
		truncated = true
	}
	mut views := []MenuItem{}
	mut admin := map[string]string{}
	mut admin_extra := []string{}
	mut auth := []PlusAuth{}
	mut auth_raw := []string{}
	mut info_items := []PlusInfoItem{}
	mut info_menu := ?Menu(none)
	for blk in blocks {
		match blk.name {
			'+VIEW:' {
				for line in blk.lines {
					if item := parse_menu_line(line, base_host, base_port) {
						views << item
					}
				}
			}
			'+INFO:' {
				body := blk.lines.join('\r\n') + '\r\n.\r\n'
				info_menu = parse_menu(body, base_host, base_port, max_lines) or { Menu{} }
				info_items = parse_plus_info_items(blk.lines, base_host, base_port)
			}
			'+ADMIN:' {
				for line in blk.lines {
					colon := line.index(':') or {
						admin_extra << line
						continue
					}
					if line.starts_with('+') {
						admin_extra << line
						continue
					}
					admin[line[..colon].trim_space()] = line[colon + 1..].trim_space()
				}
			}
			'+AUTH:' {
				auth_raw = blk.lines.clone()
				for line in blk.lines {
					auth << parse_plus_auth(line)
				}
			}
			else {}
		}
	}
	return PlusResponse{
		status:      status
		message:     message
		blocks:      blocks
		views:       views
		admin:       admin
		admin_extra: admin_extra
		auth:        auth
		auth_raw:    auth_raw
		info_items:  info_items
		info_menu:   info_menu
		truncated:   truncated
	}
}

fn parse_plus_auth(line string) PlusAuth {
	tab := line.index('\t') or { -1 }
	if tab >= 0 {
		return PlusAuth{
			scheme:  line[..tab].trim_space()
			details: line[tab + 1..].trim_space()
			raw:     line
		}
	}
	colon := line.index(':') or { -1 }
	if colon >= 0 {
		return PlusAuth{
			scheme:  line[..colon].trim_space()
			details: line[colon + 1..].trim_space()
			raw:     line
		}
	}
	return PlusAuth{ scheme: line.trim_space(), raw: line }
}

// parse_plus_info_items parses +INFO: menu lines and their nested attribute
// blocks (+ADMIN:, +VIEWS:, +ABSTRACT:) including tab-delimited Gopher+ extras.
fn parse_plus_info_items(lines []string, base_host string, base_port u16) []PlusInfoItem {
	mut items := []PlusInfoItem{}
	mut sub := PlusBlock{}
	mut in_sub := false
	for line in lines {
		if new_item := parse_menu_line(line, base_host, base_port) {
			if in_sub && sub.name != '' {
				mut prev := items[items.len - 1]
				prev.blocks << sub
				items[items.len - 1] = prev
				in_sub = false
			}
			mut attrs := map[string]string{}
			fields := new_item.extra.split('\t')
			for i := 0; i + 1 < fields.len; i += 2 {
				if fields[i] != '' {
					attrs[fields[i]] = fields[i + 1]
				}
			}
			items << PlusInfoItem{
				item:  new_item
				attrs: attrs
			}
			continue
		}
		if line.len > 2 && line.starts_with('+') && line.ends_with(':') {
			if in_sub && sub.name != '' && items.len > 0 {
				mut prev := items[items.len - 1]
				prev.blocks << sub
				items[items.len - 1] = prev
			}
			sub = PlusBlock{ name: line }
			in_sub = true
			continue
		}
		if in_sub && items.len > 0 {
			sub.lines << unstuff_dot(line)
		}
	}
	if in_sub && sub.name != '' && items.len > 0 {
		mut prev := items[items.len - 1]
		prev.blocks << sub
		items[items.len - 1] = prev
	}
	return items
}

// render_menu formats a menu as agent-readable Markdown-like lines.
pub fn render_menu(menu Menu, limit int, show_types bool) string {
	mut b := strings.Builder{}
	mut n := menu.items.len
	if limit > 0 && limit < n {
		n = limit
	}
	for i := 0; i < n; i++ {
		item := menu.items[i]
		if show_types {
			b.write_string('[${item.type_char} ${item.label}] ${item.name}\n  ${item.url}\n')
		} else {
			b.write_string('${item.type_char} ${item.name}\t${item.url}\n')
		}
	}
	if menu.items.len > n {
		b.write_string('... (${menu.items.len - n} more items; raise max_items)\n')
	}
	if menu.truncated {
		b.write_string('... (menu exceeded line limit; set max_items higher)\n')
	}
	return b.str()
}
