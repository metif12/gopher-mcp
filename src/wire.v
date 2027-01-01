// Network policy, connection handling and CRLF line reading for gopher wire I/O.
module main

import io
import net
import net.ssl
import os
import strconv
import strings
import time

pub struct Policy {
pub mut:
	allow_private   bool
	allow_hosts     []string
	connect_timeout time.Duration
	read_timeout    time.Duration
	max_bytes       int
	max_menu_lines  int
	max_line_len    int
	max_depth       int
	max_nodes       int
	tls_insecure    bool
	tls_ca          string
	socks5          string
	cache_dir       string
	cache_ttl_s     i64
}

// with_allow_private returns a copy of the policy that permits private targets.
pub fn (p Policy) with_allow_private() Policy {
	mut out := p
	out.allow_private = true
	return out
}

// default_policy returns conservative limits used when no flags are set.
pub fn default_policy() Policy {
	return Policy{
		allow_private:   false
		connect_timeout: 5 * time.second
		read_timeout:    10 * time.second
		max_bytes:       262144
		max_menu_lines:  500
		max_line_len:    4096
		max_depth:       3
		max_nodes:       100
	}
}

// policy_from_env builds a Policy from GOPHER_MCP_* environment variables.
// The MCP server is configured before serving, so handlers can construct the
// same policy without mutable global state.
pub fn policy_from_env() Policy {
	p := default_policy()
	mut allow_private := p.allow_private
	if os.getenv('GOPHER_MCP_ALLOW_PRIVATE') == '1' {
		allow_private = true
	}
	mut allow_hosts := []string{}
	raw_hosts := os.getenv('GOPHER_MCP_ALLOW_HOSTS')
	if raw_hosts != '' {
		for entry in raw_hosts.split(',') {
			e := entry.trim_space().to_lower()
			if e != '' {
				allow_hosts << e
			}
		}
	}
	connect_ms := env_int('GOPHER_MCP_CONNECT_TIMEOUT_MS', 5000)
	read_ms := env_int('GOPHER_MCP_READ_TIMEOUT_MS', 10000)
	max_bytes := env_int('GOPHER_MCP_MAX_BYTES', p.max_bytes)
	max_items := env_int('GOPHER_MCP_MAX_ITEMS', p.max_menu_lines)
	max_depth := env_int('GOPHER_MCP_MAX_DEPTH', p.max_depth)
	max_nodes := env_int('GOPHER_MCP_MAX_NODES', p.max_nodes)
	return Policy{
		allow_private:   allow_private
		allow_hosts:     allow_hosts
		connect_timeout: time.Duration(connect_ms) * time.millisecond
		read_timeout:    time.Duration(read_ms) * time.millisecond
		max_bytes:       if max_bytes > 0 { max_bytes } else { p.max_bytes }
		max_menu_lines:  if max_items > 0 { max_items } else { p.max_menu_lines }
		max_line_len:    p.max_line_len
		max_depth:       if max_depth > 0 { max_depth } else { p.max_depth }
		max_nodes:       if max_nodes > 0 { max_nodes } else { p.max_nodes }
		tls_insecure:    os.getenv('GOPHER_MCP_TLS_INSECURE') == '1'
		tls_ca:          os.getenv('GOPHER_MCP_TLS_CA')
		socks5:          os.getenv('GOPHER_MCP_SOCKS5')
		cache_dir:       os.getenv('GOPHER_MCP_CACHE_DIR')
		cache_ttl_s:     env_int('GOPHER_MCP_CACHE_TTL_S', 300)
	}
}

fn env_int(key string, fallback int) int {
	v := os.getenv(key)
	if v == '' {
		return fallback
	}
	return strconv.atoi(v) or { fallback }
}

// check_target enforces the SSRF policy: private/loopback addresses are denied
// by default and every resolved address is checked before dialing.
pub fn (p Policy) check_target(host string, port u16) ![]string {
	h := host.to_lower().trim('[]')
	if p.allow_private {
		return [host]
	}
	for allowed in p.allow_hosts {
		if allowed == h || allowed == '${h}:${port}' {
			return [host]
		}
	}
	addrs := net.resolve_addrs('[${host}]:${port}', .unspec, .tcp) or {
		return error('cannot resolve ${host}: ${err.msg()}')
	}
	if addrs.len == 0 {
		return error('no addresses resolved for ${host}')
	}
	mut dial_addrs := []string{}
	for addr in addrs {
		s := addr.str()
		mut ip, _ := net.split_address(s)!
		ip = ip.trim('[]')
		if is_private_ip(ip) {
			return error('blocked private/loopback address for ${host} (${ip}); use --allow-private or --allow-host')
		}
		if !(ip in dial_addrs) {
			dial_addrs << ip
		}
	}
	return dial_addrs
}

// is_private_ip reports whether an IP literal is loopback, private,
// link-local, unspecified, multicast, reserved or an IPv4-mapped address
// wrapping any of those.
pub fn is_private_ip(raw string) bool {
	mut ip := raw.trim('[]')
	zone_idx := ip.index('%') or { -1 }
	if zone_idx >= 0 {
		ip = ip[..zone_idx]
	}
	ip = ip.to_lower()
	if ip.contains('.') && !ip.contains(':') {
		return is_private_ipv4(ip)
	}
	if ip.starts_with('::ffff:') {
		tail := ip['::ffff:'.len..]
		if tail.contains('.') {
			return is_private_ipv4(tail)
		}
	}
	if ip == '::' || ip == '::1' || ip.starts_with('::') {
		// Includes IPv4-compatible ::a.b.c.d and unspecified/loopback.
		return true
	}
	if ip.starts_with('fc') || ip.starts_with('fd') {
		return true // fc00::/7 unique local
	}
	if ip.len >= 3 && ip[..3] in ['fe8', 'fe9', 'fea', 'feb'] {
		return true // fe80::/10 link-local
	}
	if ip.starts_with('ff') {
		return true // multicast
	}
	if ip.starts_with('2001:db8:') || ip.starts_with('2001:2:') {
		return true // documentation / Teredo
	}
	return false
}

fn is_private_ipv4(ip string) bool {
	parts := ip.split('.')
	if parts.len != 4 {
		return true // fail closed on unparseable literals
	}
	mut octets := [4]int{}
	for i, part in parts {
		n := strconv.atoi(part) or { return true }
		if n < 0 || n > 255 {
			return true
		}
		octets[i] = n
	}
	a, b, c := octets[0], octets[1], octets[2]
	if a == 0 || a == 10 || a == 127 || a >= 224 {
		return true // unspecified, 10/8, loopback, multicast/reserved
	}
	if a == 100 && b >= 64 && b <= 127 {
		return true // 100.64/10 CGNAT
	}
	if a == 169 && b == 254 {
		return true // link-local
	}
	if a == 172 && b >= 16 && b <= 31 {
		return true // 172.16/12
	}
	if a == 192 && b == 168 {
		return true // 192.168/16
	}
	if a == 192 && b == 0 && c == 0 {
		return true // 192.0.0/24, 192.0.2/24
	}
	if a == 192 && b == 0 && c == 2 {
		return true
	}
	if a == 198 && (b == 18 || b == 19) {
		return true // 198.18/15 benchmarking
	}
	if a == 198 && b == 51 && c == 100 {
		return true // documentation
	}
	if a == 203 && b == 0 && c == 113 {
		return true // documentation
	}
	return false
}

fn is_eof(err IError) bool {
	return err is io.Eof || err.msg().contains('EOF') || err.msg().contains('closed')
}

pub struct WireLine {
pub:
	text string // line without trailing CR or LF, dot-unstuffed by the caller
	eof  bool
}

pub struct Conn {
mut:
	tcp    ?&net.TcpConn
	tls    ?&ssl.SSLConn
	buf    []u8
	pos    int
	closed bool
}

fn read_exact(mut conn net.TcpConn, n int) ![]u8 {
	mut out := []u8{len: n}
	mut got := 0
	for got < n {
		mut chunk := out[got..n].clone()
		read := conn.read(mut chunk) or { return err }
		if read <= 0 {
			return error('SOCKS5 proxy closed connection unexpectedly')
		}
		for i := 0; i < read; i++ {
			out[got + i] = chunk[i]
		}
		got += read
	}
	return out
}

// socks5_connect performs an RFC 1928 SOCKS5 handshake (no authentication)
// using a domain name so TLS hostname verification still sees the real host.
fn socks5_connect(mut conn net.TcpConn, host string, port u16) ! {
	if host.len == 0 || host.len > 255 {
		return error('invalid host for SOCKS5: ${host}')
	}
	conn.write_string('\x05\x01\x00')!
	greeting := read_exact(mut conn, 2)!
	if greeting[0] != 5 || greeting[1] != 0 {
		return error('SOCKS5 proxy rejected no-auth greeting (${greeting[0]}, ${greeting[1]})')
	}
	mut req := []u8{cap: 7 + host.len}
	req << [u8(5), 1, 0, 3, u8(host.len)]
	req << host.bytes()
	req << u8(port >> 8)
	req << u8(port & 0xff)
	conn.write_string(req.bytestr())!
	mut hdr := read_exact(mut conn, 4)!
	if hdr[0] != 5 || hdr[1] != 0 {
		return error('SOCKS5 connect failed with reply code ${hdr[1]}')
	}
	mut addr_len := 0
	match hdr[3] {
		1 { addr_len = 4 }
		3 {
			mut lenbuf := read_exact(mut conn, 1)!
			addr_len = int(lenbuf[0])
		}
		4 { addr_len = 16 }
		else { return error('SOCKS5 unknown address type ${hdr[3]}') }
	}
	_ = read_exact(mut conn, addr_len + 2)!
}

// dial_conn opens a plaintext gopher or TLS gophers connection, dialing only
// addresses validated by the policy to avoid DNS rebinding.
pub fn (p Policy) dial_conn(host string, port u16, use_tls bool) !Conn {
	addrs := p.check_target(host, port)!
	deadline := time.now().add(p.connect_timeout)
	mut last_err := 'no addresses'
	for ip in addrs {
		mut tcp := ?&net.TcpConn(none)
		if p.socks5 != '' {
			mut proxy := net.dial_tcp_with_deadline(p.socks5, deadline) or {
				last_err = err.msg()
				continue
			}
			proxy.set_read_timeout(p.read_timeout)
			proxy.set_write_timeout(p.read_timeout)
			socks5_connect(mut proxy, host, port) or {
				proxy.close() or {}
				return error('SOCKS5 connect to ${host}:${port} failed: ${err.msg()}')
			}
			tcp = proxy
		} else {
			target := if ip.contains(':') { '[${ip}]:${port}' } else { '${ip}:${port}' }
			mut direct := net.dial_tcp_with_deadline(target, deadline) or {
				last_err = err.msg()
				continue
			}
			direct.set_read_timeout(p.read_timeout)
			direct.set_write_timeout(p.read_timeout)
			tcp = direct
		}
		mut tcp_conn := tcp or { continue }
		if !use_tls {
			return Conn{
				tcp: tcp_conn
				buf: []u8{cap: 1024}
			}
		}
		mut tls_conn := ssl.new_ssl_conn(ssl.SSLConnectConfig{
			validate:      !p.tls_insecure
			verify:        p.tls_ca
			read_timeout:  p.read_timeout
			write_timeout: p.read_timeout
		}) or {
			tcp_conn.close() or {}
			return error('TLS setup failed for ${host}: ${err.msg()}')
		}
		tls_conn.connect(mut tcp_conn, host) or {
			return error('TLS handshake failed for ${host}: ${err.msg()}')
		}
		return Conn{
			tls: tls_conn
			buf: []u8{cap: 1024}
		}
	}
	return error('connect to ${host}:${port} failed: ${last_err}')
}

pub fn (mut c Conn) write_string(s string) ! {
	if tcp := c.tcp {
		tcp.write_string(s)!
		return
	}
	if tls := c.tls {
		tls.write_string(s)!
		return
	}
	return error('connection is closed')
}

fn (mut c Conn) fill() !int {
	mut chunk := [1024]u8{}
	mut n := 0
	if tcp := c.tcp {
		n = tcp.read(mut chunk)!
	} else if tls := c.tls {
		n = tls.read(mut chunk)!
	} else {
		return error('connection is closed')
	}
	c.buf = chunk[..n]
	c.pos = 0
	return n
}

// read reads up to buf.len bytes from the underlying connection.
pub fn (mut c Conn) read(mut buf []u8) !int {
	if c.pos < c.buf.len {
		mut n := buf.len
		if n > c.buf.len - c.pos {
			n = c.buf.len - c.pos
		}
		for i := 0; i < n; i++ {
			buf[i] = c.buf[c.pos + i]
		}
		c.pos += n
		return n
	}
	if tcp := c.tcp {
		return tcp.read(mut buf)!
	}
	if tls := c.tls {
		return tls.read(mut buf)!
	}
	return error('connection is closed')
}

// read_line reads one CRLF- or LF-terminated line, returning eof when the
// connection ended cleanly with no partial line. max_len bounds memory use.
pub fn (mut c Conn) read_line(max_len int) !WireLine {
	mut out := []u8{}
	for {
		if c.pos >= c.buf.len {
			n := c.fill() or {
				// TCP and TLS backends signal a clean close with an EOF error.
				if is_eof(err) {
					return WireLine{ text: '', eof: true }
				}
				return err
			}
			if n <= 0 {
				return WireLine{ text: '', eof: out.len == 0 }
			}
		}
		b := c.buf[c.pos]
		c.pos++
		if b == `\n` {
			if out.len > 0 && out[out.len - 1] == `\r` {
				out = out[..out.len - 1]
			}
			return WireLine{ text: out.bytestr(), eof: false }
		}
		out << b
		if out.len > max_len {
			return error('gopher line exceeds ${max_len} bytes')
		}
	}
}

pub fn (mut c Conn) close() {
	if c.closed {
		return
	}
	c.closed = true
	if tls := c.tls {
		tls.close() or {}
		return
	}
	if tcp := c.tcp {
		tcp.close() or {}
	}
}

// read_capped reads until EOF or max_bytes + 1 bytes (the extra byte signals
// truncation). dot_terminator strips a trailing ".\r\n" line for servers that
// violate RFC 1436 by terminating text files like menus.
pub fn (mut c Conn) read_capped(max_bytes int, dot_terminator bool) !(string, int, bool) {
	mut out := []u8{cap: 4096}
	mut chunk := [4096]u8{}
	limit := max_bytes + 1
	for out.len < limit {
		n := c.read(mut chunk) or {
			if is_eof(err) {
				break
			}
			return err
		}
		if n <= 0 {
			break
		}
		mut take := n
		if out.len + take > limit {
			take = limit - out.len
		}
		out << chunk[..take]
	}
	truncated := out.len > max_bytes
	if truncated {
		out = out[..max_bytes]
	}
	mut text := out.bytestr()
	if dot_terminator {
		// Only strip a standalone "." line, never a trailing period on a real line.
		if text == '.\r\n' || text.ends_with('\r\n.\r\n') || text.ends_with('\n.\r\n') {
			text = text[..text.len - 3]
		} else if text == '.\n' || text.ends_with('\n.\n') {
			text = text[..text.len - 2]
		}
	}
	return text, out.len, truncated
}

// summary returns a short description of the active policy limits.
pub fn (p Policy) summary() string {
	mut b := strings.Builder{}
	b.write_string('private_allowed=${p.allow_private}')
	if p.allow_hosts.len > 0 {
		b.write_string(' allow_hosts=${p.allow_hosts.join(',')}')
	}
	b.write_string(' connect_timeout_ms=${p.connect_timeout.milliseconds()}')
	b.write_string(' read_timeout_ms=${p.read_timeout.milliseconds()}')
	b.write_string(' max_bytes=${p.max_bytes} max_items=${p.max_menu_lines}')
	b.write_string(' max_depth=${p.max_depth} max_nodes=${p.max_nodes}')
	b.write_string(' tls_insecure=${p.tls_insecure}')
	if p.tls_ca != '' {
		b.write_string(' tls_ca=${p.tls_ca}')
	}
	if p.socks5 != '' {
		b.write_string(' socks5=${p.socks5}')
	}
	if p.cache_dir != '' {
		b.write_string(' cache_dir=${p.cache_dir} cache_ttl_s=${p.cache_ttl_s}')
	}
	return b.str()
}
