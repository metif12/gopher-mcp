module main

import encoding.base64

fn test_client_browse_and_all_types() {
	mut s := start_mock_server()!
	defer {
		s.stop_server()
	}
	c := Client{ policy: default_policy().with_allow_private() }
	url := 'gopher://127.0.0.1:${s.port}/1'
	res := c.fetch(url, FetchOptions{})!
	assert res.format == 'menu'
	m := res.menu or { panic('expected menu') }
	assert m.items.len >= 20
	assert !m.truncated
	assert m.items[0].kind == 'directory'
	// every RFC 1436 type char appears in the menu
	mut seen := map[u8]bool{}
	for item in m.items {
		seen[item.type_char] = true
	}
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
		`z`,
	] {
		assert seen[u8(ch)], 'missing type ${int(ch)}'
	}

	// text file (UTF-8, no dot terminator per RFC 1436)
	text_res := c.fetch('gopher://127.0.0.1:${s.port}/0readme.txt', FetchOptions{})!
	assert text_res.format == 'text'
	r := text_res.read or { panic('expected text') }
	assert r.body.contains('Hello from the gopher hole!')
	assert r.body.contains('Second line . not a terminator.')
	assert r.encoding == 'utf8'

	// HTML as text
	html_res := c.fetch('gopher://127.0.0.1:${s.port}/hpage.html', FetchOptions{})!
	hr := html_res.read or { panic('expected html') }
	assert hr.body.contains('<h1>Gopher HTML</h1>')
	assert hr.content_type.starts_with('text/html')

	// binary -> base64
	bin_res := c.fetch('gopher://127.0.0.1:${s.port}/9binary.bin', FetchOptions{})!
	assert bin_res.format == 'binary'
	br := bin_res.read or { panic('expected binary') }
	assert br.encoding == 'base64'
	assert base64.decode(br.body) == [u8(0), 1, 2, 255, 254, ...'DATA'.bytes()]

	// latin1 auto-fallback
	latin_res := c.fetch('gopher://127.0.0.1:${s.port}/0latin1.txt', FetchOptions{})!
	lr := latin_res.read or { panic('expected latin1') }
	assert lr.encoding == 'latin1'
	assert lr.body.contains('café')

	// terminal and error items are never dialed
	term_res := c.fetch('gopher://127.0.0.1:${s.port}/8telnet', FetchOptions{})!
	assert term_res.format == 'terminal'
	assert term_res.message.contains('not a gopher data item')
	err_res := c.fetch('gopher://127.0.0.1:${s.port}/3error', FetchOptions{})!
	assert err_res.format == 'error'

	// unknown type treated as binary
	unk_res := c.fetch('gopher://127.0.0.1:${s.port}/zweird.dat', FetchOptions{})!
	assert unk_res.format == 'binary'

	// dot terminator stripping is opt-in
	dot_res := c.fetch('gopher://127.0.0.1:${s.port}/0dotfile.txt', FetchOptions{
		strip_dot_terminator: true
	})!
	dr := dot_res.read or { panic('expected text') }
	assert dr.body == 'Line before terminator\r\n'

	def_dot := c.fetch('gopher://127.0.0.1:${s.port}/0dotfile.txt', FetchOptions{})!
	ddr := def_dot.read or { panic('expected text') }
	assert ddr.body == 'Line before terminator\r\n'
}

fn test_client_search_and_cso() {
	mut s := start_mock_server()!
	defer {
		s.stop_server()
	}
	c := Client{ policy: default_policy().with_allow_private() }
	menu := c.search('127.0.0.1', s.port, '/search', 'gopher docs', `7`)!
	assert menu.items.len == 2
	assert menu.items[0].name == 'Result for gopher docs'

	phone := c.search('127.0.0.1', s.port, '/phone', 'alice', `2`)!
	assert phone.items[0].name == 'Result for alice'

	reqs := s.seen_requests()
	assert '/search\tgopher docs' in reqs
	assert '/phone\talice' in reqs

	missing := c.fetch('gopher://127.0.0.1:${s.port}/7/search', FetchOptions{})!
	assert missing.format == 'search_required'
}

fn test_client_gopher_plus_and_fallback() {
	mut s := start_mock_server()!
	defer {
		s.stop_server()
	}
	c := Client{ policy: default_policy().with_allow_private() }
	plus := c.gopher_plus('gopher://127.0.0.1:${s.port}/1plus', '')!
	assert plus.status == `+`
	assert plus.message == 'OK'
	assert plus.blocks.len == 2
	assert plus.blocks[0].name == '+VIEW:'
	assert plus.blocks[0].lines[0].contains('/readme.txt')
	assert plus.blocks[1].name == '+ADMIN:'

	view := c.gopher_plus('gopher://127.0.0.1:${s.port}/1plus', '1')!
	assert view.status == `+`
	assert 'plus\t$\t1' in s.seen_requests()

	fallback := c.fetch('gopher://127.0.0.1:${s.port}/1fallback', FetchOptions{
		gopher_plus: true
	})!
	assert fallback.format == 'plus'
	fp := fallback.plus or { panic('expected plus') }
	assert fp.status == `!`
	fm := fallback.menu or { panic('expected fallback menu') }
	assert fm.items.len == 1
	assert fm.items[0].name == 'Plain fallback'
}

fn test_client_find_crawl() {
	mut s := start_mock_server()!
	defer {
		s.stop_server()
	}
	c := Client{ policy: default_policy().with_allow_private() }
	res := c.find('gopher://127.0.0.1:${s.port}/1', 'treasure', FindOptions{
		max_depth:       3
		max_nodes:       30
		same_host:       true
		include_content: true
	})!
	assert res.visited >= 3
	assert res.matches.len >= 1
	mut found_deep := false
	for m in res.matches {
		if m.url.ends_with('/0/nested.txt') {
			found_deep = true
		}
	}
	assert found_deep
	assert res.skipped_hosts >= 1

	glob := c.find('gopher://127.0.0.1:${s.port}/1', '*.html', FindOptions{
		max_depth: 2
		max_nodes: 10
	})!
	assert glob.matches.len == 1
	assert glob.matches[0].url.ends_with('/h/page.html')
}

fn test_client_limits_and_policy() {
	mut s := start_mock_server()!
	defer {
		s.stop_server()
	}
	// default policy blocks loopback
	blocked := Client{ policy: default_policy() }
	blocked.fetch('gopher://127.0.0.1:${s.port}/1', FetchOptions{}) or {
		assert err.msg().contains('blocked private')
	}

	// max_bytes cap
	small := Policy{
		allow_private:   true
		allow_hosts:     []
		connect_timeout: default_policy().connect_timeout
		read_timeout:    default_policy().read_timeout
		max_bytes:       8
		max_menu_lines:  500
		max_line_len:    4096
		max_depth:       3
		max_nodes:       100
	}
	c := Client{ policy: small }
	res := c.fetch('gopher://127.0.0.1:${s.port}/0readme.txt', FetchOptions{})!
	r := res.read or { panic('expected text') }
	assert r.truncated
	assert r.bytes == 8
	assert r.body.len == 8

	// max_items cap on menus -> truncated response error
	c.fetch('gopher://127.0.0.1:${s.port}/1', FetchOptions{}) or {
		assert err.msg().contains('exceeded')
	}
}
