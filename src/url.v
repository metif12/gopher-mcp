// gopher:// URL parsing, building and percent-encoding for RFC 1436 selectors.
module main

import net
import strings

pub struct GopherURL {
pub:
	scheme    string // 'gopher' or 'gophers'
	host      string
	port      u16
	item_type u8
pub mut:
	selector string
	query    string
}

// parse_gopher_url parses a gopher:// or gophers:// URL into its RFC 1436 parts.
// The first byte of the URL path is the gopher item type (default '1' for a
// directory), and the remainder is the selector. Query strings are used as
// search input for type-7 servers.
pub fn parse_gopher_url(raw string) !GopherURL {
	s := raw.trim_space()
	if s == '' {
		return error('empty gopher URL')
	}
	scheme_end := s.index('://') or { return error('missing scheme; expected gopher://host/...') }
	scheme := s[..scheme_end].to_lower()
	if scheme != 'gopher' && scheme != 'gophers' {
		return error('unsupported scheme "${scheme}"; expected gopher:// or gophers://')
	}
	rest := s[scheme_end + 3..]
	mut authority := rest
	mut path_query := ''
	if idx := rest.index('/') {
		authority = rest[..idx]
		path_query = rest[idx + 1..]
	}
	if authority.contains('@') {
		return error('userinfo in gopher URL is not allowed')
	}
	host, port := net.split_address(authority)!
	if host == '' || host.contains_any('\r\n\t\0') {
		return error('invalid host in gopher URL')
	}
	if port == 0 && authority.ends_with(':0') {
		return error('invalid port 0 in gopher URL')
	}
	p := if port == 0 {
		if scheme == 'gophers' { u16(443) } else { u16(70) }
	} else {
		port
	}
	mut path := path_query
	mut query := ''
	if qidx := path_query.index('?') {
		path = path_query[..qidx]
		query = percent_decode(path_query[qidx + 1..])!
	}
	decoded_path := percent_decode(path)!
	mut item_type := u8(`1`)
	mut selector := decoded_path
	if decoded_path.len > 0 {
		item_type = decoded_path.bytes()[0]
		selector = decoded_path[1..]
	}
	if selector.contains_any('\r\n\t\0') {
		return error('selector contains CR, LF, TAB or NUL')
	}
	if query.contains_any('\r\n\t\0') {
		return error('query contains CR, LF, TAB or NUL')
	}
	return GopherURL{
		scheme:    scheme
		host:      host
		port:      p
		item_type: item_type
		selector:  selector
		query:     query
	}
}

// build_gopher_url assembles a canonical gopher:// URL from its parts.
pub fn build_gopher_url(item_type u8, host string, port u16, selector string, query string) string {
	mut b := strings.Builder{}
	b.write_string('gopher://')
	if host.contains(':') && !host.starts_with('[') {
		b.write_string('[${host}]')
	} else {
		b.write_string(host)
	}
	if port != 70 {
		b.write_string(':${port}')
	}
	b.write_u8(`/`)
	b.write_u8(item_type)
	b.write_string(percent_encode(selector))
	if query != '' {
		b.write_string('?')
		b.write_string(percent_encode(query))
	}
	return b.str()
}

// percent_decode decodes %XX escapes in a gopher path or query.
pub fn percent_decode(s string) !string {
	bytes := s.bytes()
	mut out := []u8{cap: bytes.len}
	for i := 0; i < bytes.len; i++ {
		if bytes[i] == `%` {
			if i + 2 >= bytes.len {
				return error('truncated percent escape in "${s}"')
			}
			hi := hex_digit(bytes[i + 1]) or { return error('invalid percent escape in "${s}"') }
			lo := hex_digit(bytes[i + 2]) or { return error('invalid percent escape in "${s}"') }
			out << (hi << 4) | lo
			i += 2
		} else {
			out << bytes[i]
		}
	}
	return out.bytestr()
}

const hex_digits = '0123456789ABCDEF'

// percent_encode escapes all bytes that are unsafe in a gopher URL path or query.
pub fn percent_encode(s string) string {
	mut b := strings.Builder{}
	for c in s.bytes() {
		unreserved := (c >= `A` && c <= `Z`) || (c >= `a` && c <= `z`)
			|| (c >= `0` && c <= `9`) || c in [`-`, `_`, `.`, `~`, `/`]
		if unreserved {
			b.write_u8(c)
		} else {
			b.write_u8(`%`)
			b.write_u8(hex_digits[c >> 4])
			b.write_u8(hex_digits[c & 0x0f])
		}
	}
	return b.str()
}

fn hex_digit(c u8) ?u8 {
	if c >= `0` && c <= `9` {
		return c - `0`
	}
	if c >= `a` && c <= `f` {
		return c - `a` + 10
	}
	if c >= `A` && c <= `F` {
		return c - `A` + 10
	}
	return none
}
