module main

import testsupport

fn test_private_ip_detection() {
	for ip in [
		'127.0.0.1',
		'10.1.2.3',
		'172.16.0.1',
		'172.31.255.254',
		'192.168.1.1',
		'169.254.169.254',
		'100.64.0.1',
		'0.0.0.0',
		'224.0.0.1',
		'::1',
		'::',
		'fc00::1',
		'fd12::1',
		'fe80::1',
		'ff02::1',
		'::ffff:127.0.0.1',
		'::ffff:10.0.0.1',
	] {
		assert is_private_ip(ip), '${ip} should be blocked'
	}
	for ip in ['8.8.8.8', '1.1.1.1', '172.32.0.1', '2001:4860:4860::8888'] {
		assert !is_private_ip(ip), '${ip} should be public'
	}
}

fn test_policy_check_target() {
	p := default_policy()
	p.check_target('127.0.0.1', 70) or {
		assert err.msg().contains('blocked private')
	}

	allowed := Policy{
		allow_private:   false
		allow_hosts:     ['127.0.0.1']
		connect_timeout: p.connect_timeout
		read_timeout:    p.read_timeout
		max_bytes:       p.max_bytes
		max_menu_lines:  p.max_menu_lines
		max_line_len:    p.max_line_len
		max_depth:       p.max_depth
		max_nodes:       p.max_nodes
	}
	addrs := allowed.check_target('127.0.0.1', 70)!
	assert addrs.len >= 1

	open := p.with_allow_private()
	assert open.allow_private
	addrs2 := open.check_target('127.0.0.1', 70)!
	assert addrs2.len >= 1
}

fn test_read_capped_truncation_and_dot() {
	mut s := testsupport.start_mock_server(false)!
	defer {
		s.stop_server()
	}
	p := default_policy().with_allow_private()
	mut conn := p.dial_conn('127.0.0.1', s.port_number(), false)!
	defer {
		conn.close()
	}
	conn.write_string('/readme.txt\r\n')!
	data, n, truncated := conn.read_capped(10, false)!
	assert n == 10
	assert truncated
	assert data.len == 10

	mut conn2 := p.dial_conn('127.0.0.1', s.port_number(), false)!
	defer {
		conn2.close()
	}
	conn2.write_string('/dotfile.txt\r\n')!
	plain, _, _ := conn2.read_capped(1024, false)!
	assert plain.ends_with('.\r\n')
	assert plain.contains('Line before terminator')

	mut conn3 := p.dial_conn('127.0.0.1', s.port_number(), false)!
	defer {
		conn3.close()
	}
	conn3.write_string('/dotfile.txt\r\n')!
	stripped, _, _ := conn3.read_capped(1024, true)!
	assert stripped == 'Line before terminator\r\n'
}
