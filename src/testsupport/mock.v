// In-process RFC 1436 / Gopher+ / CSO / TLS mock server used by tests only.
module testsupport

import net
import net.ssl
import os
import strings
import sync
import time

pub struct MockServer {
mut:
	listener     ?&net.TcpListener
	tls_listener ?&ssl.SSLListener
	port         u16
	mu           sync.Mutex
	requests     []string
	stop         bool
}

pub fn (s &MockServer) port_number() u16 {
	return s.port
}

// start_mock_server starts a plaintext or TLS gopher mock on an ephemeral port.
pub fn start_mock_server(use_tls bool) !&MockServer {
	mut port_reserve := net.listen_tcp(.ip, '127.0.0.1:0')!
	addr := port_reserve.addr()!
	_, port := net.split_address(addr.str())!
	port_reserve.close() or {}
	mut s := &MockServer{ port: port }
	if use_tls {
		s.tls_listener = ssl.new_ssl_listener('127.0.0.1:${port}', ssl.SSLConnectConfig{
			cert:          '${@VMODROOT}/testcerts/server.crt'
			cert_key:      '${@VMODROOT}/testcerts/server.key'
			validate:      false
			read_timeout:  2 * time.second
			write_timeout: 2 * time.second
		}, ssl.SSLListenerOptions{})!
	} else {
		s.listener = net.listen_tcp(.ip, '127.0.0.1:${port}')!
	}
	spawn mock_accept_loop(mut s)
	return s
}

pub fn (mut s MockServer) stop_server() {
	s.stop = true
	if l := s.listener {
		l.close() or {}
	}
	if l := s.tls_listener {
		l.shutdown() or {}
	}
}

pub fn (mut s MockServer) seen_requests() []string {
	s.mu.lock()
	defer {
		s.mu.unlock()
	}
	return s.requests.clone()
}

fn mock_accept_loop(mut s MockServer) {
	for !s.stop {
		if l := s.tls_listener {
			mut conn := l.accept_with_timeouts(2 * time.second, 2 * time.second) or { continue }
			spawn mock_handle_tls(mut s, mut conn)
		} else if l := s.listener {
			mut conn := l.accept() or { break }
			spawn mock_handle_tcp(mut s, mut conn)
		} else {
			break
		}
	}
}

fn mock_handle_tcp(mut s MockServer, mut conn net.TcpConn) {
	defer {
		conn.close() or {}
	}
	line := conn.read_line_max(8192)
	req := line.trim_right('\r\n')
	s.record(req)
	conn.write_string(mock_response(req, '127.0.0.1', s.port)) or {}
}

fn mock_handle_tls(mut s MockServer, mut conn ssl.SSLConn) {
	defer {
		conn.shutdown() or {}
	}
	mut line := []u8{}
	mut one := [1]u8{}
	for line.len < 8192 {
		n := conn.read(mut one) or { break }
		if n <= 0 {
			break
		}
		if one[0] == `\n` {
			break
		}
		line << one[0]
	}
	req := line.bytestr().trim_right('\r')
	s.record(req)
	conn.write_string(mock_response(req, 'localhost', s.port)) or {}
}

fn (mut s MockServer) record(req string) {
	s.mu.lock()
	s.requests << req
	s.mu.unlock()
}

// free_port reserves and releases an ephemeral TCP port for test servers.
pub fn free_port() !u16 {
	mut l := net.listen_tcp(.ip, '127.0.0.1:0')!
	addr := l.addr()!
	_, port := net.split_address(addr.str())!
	l.close() or {}
	return port
}

// mcp_bin_path locates the built server executable for e2e tests.
pub fn mcp_bin_path() string {
	env := os.getenv('GOPHER_MCP_BIN')
	if env != '' {
		return env
	}
	$if windows {
		return '${@VMODROOT}/gopher-mcp.exe'
	} $else {
		return '${@VMODROOT}/gopher-mcp'
	}
}

// rpc_line builds a JSON-RPC 2.0 request for e2e tests.
pub fn rpc_line(id int, method string, params string) string {
	if params == '' {
		return '{"jsonrpc":"2.0","id":${id},"method":"${method}"}'
	}
	return '{"jsonrpc":"2.0","id":${id},"method":"${method}","params":${params}}'
}

pub struct Socks5Server {
mut:
	listener &net.TcpListener
	port     u16
	stop     bool
}

pub fn (s &Socks5Server) port_number() u16 {
	return s.port
}

pub fn (mut s Socks5Server) stop_server() {
	s.stop = true
	s.listener.close() or {}
}

// start_socks5_server starts a minimal SOCKS5 proxy that only forwards to
// 127.0.0.1, used to verify --socks5 without opening a public relay.
pub fn start_socks5_server() !&Socks5Server {
	mut l := net.listen_tcp(.ip, '127.0.0.1:0')!
	addr := l.addr()!
	_, port := net.split_address(addr.str())!
	mut s := &Socks5Server{
		listener: l
		port:     port
	}
	spawn socks5_accept_loop(mut s)
	return s
}

fn socks5_accept_loop(mut s Socks5Server) {
	for !s.stop {
		mut conn := s.listener.accept() or { break }
		spawn socks5_handle(mut conn)
	}
}

fn socks5_handle(mut conn net.TcpConn) {
	defer {
		conn.close() or {}
	}
	mut greeting := []u8{len: 3}
	if conn.read(mut greeting) or { return } < 3 {
		return
	}
	conn.write_string('\x05\x00') or { return }
	mut hdr := []u8{len: 4}
	if conn.read(mut hdr) or { return } < 4 {
		return
	}
	if hdr[3] != 3 {
		return
	}
	mut lenbuf := []u8{len: 1}
	conn.read(mut lenbuf) or { return }
	mut hostbuf := []u8{len: int(lenbuf[0])}
	conn.read(mut hostbuf) or { return }
	mut portbuf := []u8{len: 2}
	conn.read(mut portbuf) or { return }
	target := hostbuf.bytestr()
	if target != '127.0.0.1' && target.to_lower() != 'localhost' {
		conn.write_string('\x05\x02\x00\x01\x00\x00\x00\x00\x00\x00') or {}
		return
	}
	port := (int(portbuf[0]) << 8) | int(portbuf[1])
	mut upstream := net.dial_tcp('127.0.0.1:${port}') or {
		conn.write_string('\x05\x05\x00\x01\x00\x00\x00\x00\x00\x00') or {}
		return
	}
	defer {
		upstream.close() or {}
	}
	conn.write_string('\x05\x00\x00\x01\x7f\x00\x00\x01\x00\x00') or { return }
	// Forward the single gopher request line, then stream the reply until EOF.
	mut one := []u8{len: 1}
	mut req := []u8{}
	for {
		n := conn.read(mut one) or { return }
		if n <= 0 {
			return
		}
		req << one[0]
		if one[0] == `\n` {
			break
		}
	}
	upstream.write_string(req.bytestr()) or { return }
	mut chunk := []u8{len: 4096}
	for {
		n := upstream.read(mut chunk) or { break }
		if n <= 0 {
			break
		}
		conn.write_string(chunk[..n].bytestr()) or { break }
	}
}

fn mock_response(raw_req string, host string, port u16) string {
	req := raw_req.trim_left('/')
	mut b := strings.Builder{}
	if req == '' || req == '\r' || req == '\n' {
		b.write_string('1About\t/about\t${host}\t${port}\r\n')
		b.write_string('0readme.txt\t/readme.txt\t${host}\t${port}\r\n')
		b.write_string('0dotfile.txt\t/dotfile.txt\t${host}\t${port}\r\n')
		b.write_string('0latin1.txt\t/latin1.txt\t${host}\t${port}\r\n')
		b.write_string('0cp1252.txt\t/cp1252.txt\t${host}\t${port}\r\n')
		b.write_string('0cp437.txt\t/cp437.txt\t${host}\t${port}\r\n')
		b.write_string('0nested.txt\t/nested.txt\t${host}\t${port}\r\n')
		b.write_string('hpage.html\t/page.html\t${host}\t${port}\r\n')
		b.write_string('9binary.bin\t/binary.bin\t${host}\t${port}\r\n')
		b.write_string('9logo.png\t/logo.png\t${host}\t${port}\r\n')
		b.write_string('gImage\t/image.gif\t${host}\t${port}\r\n')
		b.write_string('IImage\t/image.dat\t${host}\t${port}\r\n')
		b.write_string('MMime\t/mime.dat\t${host}\t${port}\r\n')
		b.write_string('4BinHex\t/binhex.hqx\t${host}\t${port}\r\n')
		b.write_string('5Dos\t/dos.exe\t${host}\t${port}\r\n')
		b.write_string('6Uu\t/uu.txt\t${host}\t${port}\r\n')
		b.write_string('zWeird\t/weird.dat\t${host}\t${port}\r\n')
		b.write_string('7Search\t/search\t${host}\t${port}\r\n')
		b.write_string('2Phone\t/phone\t${host}\t${port}\r\n')
		b.write_string('3Error item\t/error\t${host}\t${port}\r\n')
		b.write_string('8Telnet\t/telnet\texample.org\t23\r\n')
		b.write_string('TTN3270\t/tn3270\texample.org\t23\r\n')
		b.write_string('+Redundant\t/redundant\t${host}\t${port}\r\n')
		b.write_string('1sub\t/sub\t${host}\t${port}\r\n')
		b.write_string('1plus\t/plus\t${host}\t${port}\r\n')
		b.write_string('1fallback\t/fallback\t${host}\t${port}\r\n')
		b.write_string('1nodot\t/nodot\t${host}\t${port}\r\n')
		b.write_string('0..DotStuffed\t/dot\t${host}\t${port}\r\n')
		b.write_string('iInformational line\terror.host\t1/i\r\n')
		b.write_string('1LocalDefault\t/local\t\t\r\n')
		b.write_string('.\r\n')
		return b.str()
	}
	if req == 'readme.txt' {
		b.write_string('Hello from the gopher hole!\r\nSecond line . not a terminator.\r\n')
		return b.str()
	}
	if req == 'dotfile.txt' {
		b.write_string('Line before terminator\r\n.\r\n')
		return b.str()
	}
	if req == 'latin1.txt' {
		b.write_string('caf\xe9\r\n')
		return b.str()
	}
	if req == 'cp1252.txt' {
		b.write_string('price: 10\x80\r\n')
		return b.str()
	}
	if req == 'cp437.txt' {
		b.write_string('\xdb\xc4\xb3\r\n')
		return b.str()
	}
	if req == 'page.html' {
		b.write_string('<h1>Gopher HTML</h1>\r\n')
		return b.str()
	}
	if req == 'binary.bin' {
		b.write_string('\x00\x01\x02\xff\xfeDATA')
		return b.str()
	}
	if req == 'logo.png' {
		b.write_string('\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR\x00\x00\x00\x01')
		return b.str()
	}
	if req.starts_with('search\t') || req.starts_with('phone\t') {
		query := req.all_after('\t')
		b.write_string('0Result for ${query}\t/result\t${host}\t${port}\r\n')
		b.write_string('1Directory result\t/sub\t${host}\t${port}\r\n')
		b.write_string('.\r\n')
		return b.str()
	}
	if req == 'query classic' {
		b.write_string('Full name: Alice Classic\r\nEmail: classic@example.org\r\n\r\n')
		b.write_string('Full name: Bob Classic\r\nEmail: bob@example.org\r\n\r\n')
		return b.str()
	}
	if req.starts_with('query ') {
		query := req['query '.len..]
		b.write_string('-200: 1:         email: alice@example.org\r\n')
		b.write_string('-200: 1:          name: Alice ${query}\r\n')
		b.write_string('-200: 2:         email: bob@example.org\r\n')
		b.write_string('-200: 2:          name: Bob Smith\r\n')
		b.write_string('200:Ok.\r\n')
		return b.str()
	}
	if req == 'fields' || req == 'siteinfo' || req == 'status' || req == 'help' {
		b.write_string('-200:1:name:Full name\r\n')
		b.write_string('-200:1:email:E-mail address\r\n')
		b.write_string('200:Ok.\r\n')
		return b.str()
	}
	if req == 'cso-plain\talice' {
		b.write_string('Full name: Alice Smith\r\nEmail: alice@example.org\r\n\r\n')
		return b.str()
	}
	if req == 'sub' {
		b.write_string('0Deep doc\t/nested.txt\t${host}\t${port}\r\n')
		b.write_string('1Deeper\t/deeper\t${host}\t${port}\r\n')
		b.write_string('1OffHost\t/other\texample.org\t70\r\n')
		b.write_string('.\r\n')
		return b.str()
	}
	if req == 'deeper' {
		b.write_string('0Hidden treasure\t/nested.txt\t${host}\t${port}\r\n')
		b.write_string('.\r\n')
		return b.str()
	}
	if req == 'nested.txt' {
		b.write_string('nested document about treasure\r\n')
		return b.str()
	}
	if req == 'plus\t$' || req.starts_with('plus\t$\t') {
		b.write_string('+\tOK\r\n')
		b.write_string('+VIEW:\r\n')
		b.write_string('0 Text\t/readme.txt\t${host}\t${port}\r\n')
		b.write_string('9 Binary\t/binary.bin\t${host}\t${port}\r\n')
		b.write_string('.\r\n')
		b.write_string('+INFO:\r\n')
		b.write_string('0Info doc\t/readme.txt\t${host}\t${port}\t!\t1\r\n')
		b.write_string('.\r\n')
		b.write_string('+ADMIN:\r\n')
		b.write_string('Admin: Gopher+ test\r\n')
		b.write_string('+VIEWS:\r\n')
		b.write_string('  text/plain: <128b>\r\n')
		b.write_string('.\r\n')
		b.write_string('+AUTH:\r\n')
		b.write_string('Auth: none required\r\n')
		b.write_string('.\r\n')
		b.write_string('.\r\n')
		return b.str()
	}
	if req == 'fallback\t$' {
		b.write_string('!\tGopher+ not supported\r\n')
		b.write_string('0Plain fallback\t/readme.txt\t${host}\t${port}\r\n')
		b.write_string('.\r\n')
		return b.str()
	}
	if req == 'nodot' {
		b.write_string('0Truncated item\t/readme.txt\t${host}\t${port}\r\n')
		return b.str()
	}
	b.write_string('3Not found: ${req}\t/error\t${host}\t${port}\r\n')
	b.write_string('.\r\n')
	return b.str()
}
