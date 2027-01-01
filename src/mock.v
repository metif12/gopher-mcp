// In-process RFC 1436 + Gopher+ mock server used by unit and e2e tests.
module main

import net
import strings
import sync

struct MockServer {
mut:
	listener &net.TcpListener
	port     u16
	mu       sync.Mutex
	requests []string
	stop     bool
}

fn start_mock_server() !&MockServer {
	mut listener := net.listen_tcp(.ip, '127.0.0.1:0')!
	addr := listener.addr()!
	_, port := net.split_address(addr.str())!
	mut s := &MockServer{
		listener: listener
		port:     port
	}
	spawn mock_accept_loop(mut s)
	return s
}

fn (mut s MockServer) stop_server() {
	s.stop = true
	s.listener.close() or {}
}

fn (mut s MockServer) seen_requests() []string {
	s.mu.lock()
	defer {
		s.mu.unlock()
	}
	return s.requests.clone()
}

fn mock_accept_loop(mut s MockServer) {
	for !s.stop {
		mut conn := s.listener.accept() or { break }
		spawn mock_handle(mut s, mut conn)
	}
}

fn mock_handle(mut s MockServer, mut conn net.TcpConn) {
	defer {
		conn.close() or {}
	}
	line := conn.read_line_max(8192)
	req := line.trim_right('\r\n')
	s.mu.lock()
	s.requests << req
	s.mu.unlock()
	port := s.port
	host := '127.0.0.1'
	response := mock_response(req, host, port)
	conn.write_string(response) or {}
}

fn mock_response(raw_req string, host string, port u16) string {
	req := raw_req.trim_left('/')
	mut b := strings.Builder{}
	if req == '' || req == '\r' || req == '\n' {
		b.write_string('1About\t/about\t${host}\t${port}\r\n')
		b.write_string('0readme.txt\t/readme.txt\t${host}\t${port}\r\n')
		b.write_string('0dotfile.txt\t/dotfile.txt\t${host}\t${port}\r\n')
		b.write_string('0latin1.txt\t/latin1.txt\t${host}\t${port}\r\n')
		b.write_string('0nested.txt\t/nested.txt\t${host}\t${port}\r\n')
		b.write_string('hpage.html\t/page.html\t${host}\t${port}\r\n')
		b.write_string('9binary.bin\t/binary.bin\t${host}\t${port}\r\n')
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
	if req == 'page.html' {
		b.write_string('<h1>Gopher HTML</h1>\r\n')
		return b.str()
	}
	if req == 'binary.bin' {
		b.write_string('\x00\x01\x02\xff\xfeDATA')
		return b.str()
	}
	if req.starts_with('search\t') || req.starts_with('phone\t') {
		query := req.all_after('\t')
		b.write_string('0Result for ${query}\t/result\t${host}\t${port}\r\n')
		b.write_string('1Directory result\t/sub\t${host}\t${port}\r\n')
		b.write_string('.\r\n')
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
		b.write_string('1\tText\t/readme.txt\t${host}\t${port}\r\n')
		b.write_string('9\tBinary\t/binary.bin\t${host}\t${port}\r\n')
		b.write_string('.\r\n')
		b.write_string('+ADMIN:\r\n')
		b.write_string('Admin: Gopher+ test\r\n')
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
