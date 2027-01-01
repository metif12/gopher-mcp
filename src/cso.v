// CSO phone-book (RFC 1436 type 2) client: Bucktooth/buphd and classic ph.
module main

import strings

pub struct CSOEntry {
pub:
	index  int
	fields map[string]string
}

pub struct CSOResult {
pub:
	host    string
	port    u16
	query   string
	entries []CSOEntry
	status  string
	raw     string
	format  string // 'bucktooth' or 'classic'
}

// cso_query performs a CSO phone-book query against a type-2 server.
// Bucktooth's buphd accepts command lines such as "query <terms>", "fields",
// "status", "siteinfo", "help" and "quit", answering with "-200:" data lines
// and a final "<code>:<message>" status line. Classic CSO/ph servers accept
// "<field>=<value>" and return plain "Field: value" blocks separated by blanks.
pub fn (c Client) cso_query(host string, port u16, query string) !CSOResult {
	q := query.trim_space()
	if q == '' {
		return error('CSO query is required')
	}
	if q.contains_any('\r\n\0') {
		return error('CSO query contains CR, LF or NUL')
	}
	command := if q in ['fields', 'siteinfo', 'status', 'help', 'quit'] {
		q
	} else if q.contains('=') {
		q
	} else {
		'query ${q}'
	}
	mut conn := c.policy.dial_conn(host, port, false) or { return err }
	defer {
		conn.close()
	}
	conn.write_string('${command}\r\n')!
	mut b := strings.Builder{}
	mut size := 0
	for b.len <= c.policy.max_bytes {
		line := conn.read_line(c.policy.max_line_len) or {
			conn.close()
			return err
		}
		if line.eof {
			break
		}
		size += line.text.len + 2
		if size > c.policy.max_bytes {
			return error('CSO response exceeded ${c.policy.max_bytes} bytes')
		}
		b.write_string(line.text)
		b.write_string('\r\n')
		if is_cso_status(line.text) {
			break
		}
	}
	return parse_cso(host, port, q, b.str())
}

fn is_cso_status(line string) bool {
	if line.len < 4 || line.bytes()[3] != `:` {
		return false
	}
	for c in line[..3].bytes() {
		if c < `0` || c > `9` {
			return false
		}
	}
	return true
}

// parse_cso parses both Bucktooth-style "-200:" replies and classic ph blocks.
pub fn parse_cso(host string, port u16, query string, raw string) CSOResult {
	lines := raw.split_into_lines()
	mut is_bucktooth := false
	for line in lines {
		t := line.trim_space()
		if t.starts_with('-200:') || t.starts_with('200:') || t.starts_with('598:') {
			is_bucktooth = true
			break
		}
	}
	mut entries := []CSOEntry{}
	mut status := ''
	if is_bucktooth {
		mut by_index := map[int]int{}
		for line in lines {
			t := line.trim_space()
			if t.starts_with('-200:') {
				rest := t['-200:'.len..].trim_space()
				parts := rest.split(':')
				if parts.len >= 3 {
					idx := strconv_atoi_def(parts[0].trim_space(), 0)
					field := parts[1].trim_space()
					value := parts[2..].join(':').trim_space()
					mut pos := by_index[idx] or { -1 }
					if pos < 0 {
						pos = entries.len
						by_index[idx] = pos
						entries << CSOEntry{ index: idx }
					}
					mut fields := entries[pos].fields.clone()
					fields[field] = value
					entries[pos] = CSOEntry{
						index:  idx
						fields: fields
					}
				}
			} else if is_cso_status(t) {
				status = t
			}
		}
	} else {
		mut block := []string{}
		for line in lines {
			if line.trim_space() == '' {
				if block.len > 0 {
					entries << classic_entry(entries.len + 1, block)
					block = []
				}
				continue
			}
			block << line
		}
		if block.len > 0 {
			entries << classic_entry(entries.len + 1, block)
		}
	}
	return CSOResult{
		host:    host
		port:    port
		query:   query
		entries: entries
		status:  status
		raw:     raw
		format:  if is_bucktooth { 'bucktooth' } else { 'classic' }
	}
}

fn classic_entry(index int, lines []string) CSOEntry {
	mut fields := map[string]string{}
	for line in lines {
		colon := line.index(':') or { continue }
		key := line[..colon].trim_space()
		if key == '' {
			continue
		}
		fields[key] = line[colon + 1..].trim_space()
	}
	return CSOEntry{
		index:  index
		fields: fields
	}
}

fn strconv_atoi_def(s string, fallback int) int {
	if s.len == 0 || s.len > 6 {
		return fallback
	}
	for c in s.bytes() {
		if c < `0` || c > `9` {
			return fallback
		}
	}
	return s.int()
}

// render formats CSO entries for MCP text results.
pub fn (r CSOResult) render() string {
	mut b := strings.Builder{}
	b.write_string('CSO ${r.format} query "${r.query}" at ${r.host}:${r.port}: ${r.entries.len} entr(y|ies)\n')
	mut keys := []string{}
	for e in r.entries {
		for k in e.fields.keys() {
			if !(k in keys) {
				keys << k
			}
		}
	}
	keys.sort()
	for e in r.entries {
		b.write_string('[${e.index}]\n')
		for k in keys {
			if v := e.fields[k] {
				b.write_string('  ${k}: ${v}\n')
			}
		}
	}
	if r.status != '' {
		b.write_string('status: ${r.status}\n')
	}
	if r.entries.len == 0 && r.raw.trim_space() != '' {
		b.write_string(r.raw)
	}
	return b.str()
}
