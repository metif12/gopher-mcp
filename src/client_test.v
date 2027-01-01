module main

import encoding.base64
import os
import testsupport
import time

fn test_client_browse_and_all_types() {
	mut s := testsupport.start_mock_server(false)!
	defer {
		s.stop_server()
	}
	c := Client{ policy: default_policy().with_allow_private() }
	url := 'gopher://127.0.0.1:${s.port_number()}/1'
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
	text_res := c.fetch('gopher://127.0.0.1:${s.port_number()}/0readme.txt', FetchOptions{})!
	assert text_res.format == 'text'
	r := text_res.read or { panic('expected text') }
	assert r.body.contains('Hello from the gopher hole!')
	assert r.body.contains('Second line . not a terminator.')
	assert r.encoding == 'utf8'

	// HTML as text
	html_res := c.fetch('gopher://127.0.0.1:${s.port_number()}/hpage.html', FetchOptions{})!
	hr := html_res.read or { panic('expected html') }
	assert hr.body.contains('<h1>Gopher HTML</h1>')
	assert hr.content_type.starts_with('text/html')

	// binary -> base64
	bin_res := c.fetch('gopher://127.0.0.1:${s.port_number()}/9binary.bin', FetchOptions{})!
	assert bin_res.format == 'binary'
	br := bin_res.read or { panic('expected binary') }
	assert br.encoding == 'base64'
	assert base64.decode(br.body) == [u8(0), 1, 2, 255, 254, ...'DATA'.bytes()]

	// latin1 auto-fallback
	latin_res := c.fetch('gopher://127.0.0.1:${s.port_number()}/0latin1.txt', FetchOptions{})!
	lr := latin_res.read or { panic('expected latin1') }
	assert lr.encoding == 'cp1252' || lr.encoding == 'latin1'
	assert lr.body.contains('café')

	// terminal and error items are never dialed
	term_res := c.fetch('gopher://127.0.0.1:${s.port_number()}/8telnet', FetchOptions{})!
	assert term_res.format == 'terminal'
	assert term_res.message.contains('not a gopher data item')
	err_res := c.fetch('gopher://127.0.0.1:${s.port_number()}/3error', FetchOptions{})!
	assert err_res.format == 'error'

	// unknown type treated as binary
	unk_res := c.fetch('gopher://127.0.0.1:${s.port_number()}/zweird.dat', FetchOptions{})!
	assert unk_res.format == 'binary'

	// dot terminator stripping is opt-in
	dot_res := c.fetch('gopher://127.0.0.1:${s.port_number()}/0dotfile.txt', FetchOptions{
		strip_dot_terminator: true
	})!
	dr := dot_res.read or { panic('expected text') }
	assert dr.body == 'Line before terminator\r\n'

	def_dot := c.fetch('gopher://127.0.0.1:${s.port_number()}/0dotfile.txt', FetchOptions{})!
	ddr := def_dot.read or { panic('expected text') }
	assert ddr.body == 'Line before terminator\r\n'
}

fn test_client_search_and_cso() {
	mut s := testsupport.start_mock_server(false)!
	defer {
		s.stop_server()
	}
	c := Client{ policy: default_policy().with_allow_private() }
	menu := c.search('127.0.0.1', s.port_number(), '/search', 'gopher docs', `7`)!
	assert menu.items.len == 2
	assert menu.items[0].name == 'Result for gopher docs'

	phone := c.search('127.0.0.1', s.port_number(), '/phone', 'alice', `2`)!
	assert phone.items[0].name == 'Result for alice'

	reqs := s.seen_requests()
	assert '/search\tgopher docs' in reqs
	assert '/phone\talice' in reqs

	missing := c.fetch('gopher://127.0.0.1:${s.port_number()}/7/search', FetchOptions{})!
	assert missing.format == 'search_required'
}

fn test_client_gopher_plus_and_fallback() {
	mut s := testsupport.start_mock_server(false)!
	defer {
		s.stop_server()
	}
	c := Client{ policy: default_policy().with_allow_private() }
	plus := c.gopher_plus('gopher://127.0.0.1:${s.port_number()}/1plus', '')!
	assert plus.status == `+`
	assert plus.message == 'OK'
	assert plus.blocks.len == 4
	assert plus.blocks[0].name == '+VIEW:'
	assert plus.blocks[0].lines[0].contains('/readme.txt')
	assert plus.blocks[1].name == '+INFO:'
	assert plus.blocks[2].name == '+ADMIN:'
	assert plus.blocks[3].name == '+AUTH:'
	assert plus.views.len == 2
	assert plus.views[0].url.ends_with('/0/readme.txt')
	assert plus.admin['Admin'] == 'Gopher+ test'
	assert plus.admin_extra.len >= 1
	assert plus.auth.len == 1
	if im := plus.info_menu {
		assert im.items.len == 1
		assert im.items[0].extra == '!\t1'
	} else {
		assert false
	}

	view := c.gopher_plus('gopher://127.0.0.1:${s.port_number()}/1plus', '1')!
	assert view.status == `+`
	assert 'plus\t$\t1' in s.seen_requests()

	fallback := c.fetch('gopher://127.0.0.1:${s.port_number()}/1fallback', FetchOptions{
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
	mut s := testsupport.start_mock_server(false)!
	defer {
		s.stop_server()
	}
	c := Client{ policy: default_policy().with_allow_private() }
	res := c.find('gopher://127.0.0.1:${s.port_number()}/1', 'treasure', FindOptions{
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

	glob := c.find('gopher://127.0.0.1:${s.port_number()}/1', '*.html', FindOptions{
		max_depth: 2
		max_nodes: 10
	})!
	assert glob.matches.len == 1
	assert glob.matches[0].url.ends_with('/h/page.html')
}

fn test_client_limits_and_policy() {
	mut s := testsupport.start_mock_server(false)!
	defer {
		s.stop_server()
	}
	// default policy blocks loopback
	blocked := Client{ policy: default_policy() }
	blocked.fetch('gopher://127.0.0.1:${s.port_number()}/1', FetchOptions{}) or {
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
	res := c.fetch('gopher://127.0.0.1:${s.port_number()}/0readme.txt', FetchOptions{})!
	r := res.read or { panic('expected text') }
	assert r.truncated
	assert r.bytes == 8
	assert r.body.len == 8

	// max_items cap on menus -> truncated response error
	c.fetch('gopher://127.0.0.1:${s.port_number()}/1', FetchOptions{}) or {
		assert err.msg().contains('exceeded')
	}
}

fn test_client_gopher_plus_view_fetch() {
	mut s := testsupport.start_mock_server(false)!
	defer {
		s.stop_server()
	}
	c := Client{ policy: default_policy().with_allow_private() }
	url := 'gopher://127.0.0.1:${s.port_number()}/1plus'
	text_view := c.fetch(url, FetchOptions{ gopher_plus: true, fetch_view: true, view: '0' })!
	assert text_view.format == 'plus_view'
	assert text_view.message.contains('Text')
	vr := text_view.read or { panic('expected view text') }
	assert vr.body.contains('Hello from the gopher hole!')
	if p := text_view.plus {
		assert p.views.len == 2
	}

	bin_view := c.fetch(url, FetchOptions{
		gopher_plus: true
		fetch_view:  true
		view:        '/binary.bin'
	})!
	assert bin_view.format == 'plus_view'
	br := bin_view.read or { panic('expected binary view') }
	assert br.encoding == 'base64'
	assert br.content_type == 'application/octet-stream'
}

fn test_client_find_regex() {
	mut s := testsupport.start_mock_server(false)!
	defer {
		s.stop_server()
	}
	c := Client{ policy: default_policy().with_allow_private() }
	res := c.find('gopher://127.0.0.1:${s.port_number()}/1', '(Hidden|Deep) (treasure|doc)', FindOptions{
		max_depth: 3
		max_nodes: 30
		regex:     true
	})!
	assert res.matches.len >= 2
	mut found := false
	for m in res.matches {
		if m.name == 'Hidden treasure' {
			found = true
		}
	}
	assert found

	c.find('gopher://127.0.0.1:${s.port_number()}/1', '[', FindOptions{ regex: true }) or {
		assert err.msg().len > 0
	}
}

fn test_client_tls_validated_and_insecure() {
	mut s := testsupport.start_mock_server(true)!
	defer {
		s.stop_server()
	}
	base := default_policy().with_allow_private()
	mut trusted := base
	trusted.tls_ca = '${@VMODROOT}/testcerts/ca.crt'
	c := Client{ policy: trusted }
	res := c.fetch('gophers://localhost:${s.port_number()}/0readme.txt', FetchOptions{})!
	assert res.format == 'text'
	r := res.read or { panic('expected TLS text') }
	assert r.body.contains('Hello from the gopher hole!')

	// Without a trusted CA, validation must fail (certificate error or timeout).
	mut strict := base
	strict.read_timeout = 3 * time.second
	c_strict := Client{ policy: strict }
	c_strict.fetch('gophers://localhost:${s.port_number()}/0readme.txt', FetchOptions{}) or {
		assert err.msg().len > 0
	}

	// Explicit insecure opt-in succeeds.
	mut insecure := base
	insecure.tls_insecure = true
	c_insecure := Client{ policy: insecure }
	res2 := c_insecure.fetch('gophers://localhost:${s.port_number()}/0readme.txt', FetchOptions{})!
	assert res2.format == 'text'
}

fn test_client_gopher_plus_dollar_suffix() {
	mut s := testsupport.start_mock_server(false)!
	defer {
		s.stop_server()
	}
	c := Client{ policy: default_policy().with_allow_private() }
	res := c.fetch('gopher://127.0.0.1:${s.port_number()}/1plus$', FetchOptions{})!
	assert res.format == 'plus'
	p := res.plus or { panic('expected plus') }
	assert p.status == `+`
	assert p.views.len == 2
	assert 'plus\t$' in s.seen_requests()
}

fn test_client_cache_and_resume() {
	mut s := testsupport.start_mock_server(false)!
	defer {
		s.stop_server()
	}
	cache_dir := os.join_path(os.temp_dir(), 'gopher-mcp-cache-test-${s.port_number()}')
	os.rmdir_all(cache_dir) or {}
	defer {
		os.rmdir_all(cache_dir) or {}
	}
	p := default_policy().with_allow_private()
	cache := Cache{ dir: cache_dir, ttl: 60 }
	c := Client{ policy: p, cache: cache }
	url := 'gopher://127.0.0.1:${s.port_number()}/1'
	first := c.fetch(url, FetchOptions{ use_cache: true })!
	assert first.format == 'menu'
	n1 := s.seen_requests().len

	second := c.fetch(url, FetchOptions{ use_cache: true })!
	assert second.format == 'menu'
	assert s.seen_requests().len == n1 // served from cache
	count, bytes := cache.stats()!
	assert count >= 1 && bytes > 0

	res := c.find(url, 'treasure', FindOptions{ max_depth: 3, max_nodes: 20, resume: true })!
	assert res.matches.len >= 1
	frontier := cache.frontier_path(url)
	assert os.exists(frontier)
	n2 := s.seen_requests().len
	res2 := c.find(url, 'treasure', FindOptions{ max_depth: 3, max_nodes: 20, resume: true })!
	assert res2.matches.len >= res.matches.len
	assert s.seen_requests().len == n2 // all nodes came from cache
	cache.clear()!
	cleared, _ := cache.stats()!
	assert cleared == 0
}

fn test_client_socks5_proxy() {
	mut gopher := testsupport.start_mock_server(false)!
	defer {
		gopher.stop_server()
	}
	mut proxy := testsupport.start_socks5_server()!
	defer {
		proxy.stop_server()
	}
	mut p := default_policy().with_allow_private()
	p.socks5 = '127.0.0.1:${proxy.port_number()}'
	c := Client{ policy: p }
	res := c.fetch('gopher://127.0.0.1:${gopher.port_number()}/0readme.txt', FetchOptions{})!
	assert res.format == 'text'
	r := res.read or { panic('expected proxied text') }
	assert r.body.contains('Hello from the gopher hole!')
}
