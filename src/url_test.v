module main

fn test_parse_gopher_url_basics() {
	u := parse_gopher_url('gopher://gopher.floodgap.com/1/about')!
	assert u.scheme == 'gopher'
	assert u.host == 'gopher.floodgap.com'
	assert u.port == 70
	assert u.item_type == `1`
	assert u.selector == '/about'
	assert u.query == ''

	root := parse_gopher_url('gopher://example.org/')!
	assert root.item_type == `1`
	assert root.selector == ''
	assert root.port == 70

	no_path := parse_gopher_url('gopher://example.org')!
	assert no_path.item_type == `1`
	assert no_path.selector == ''

	custom := parse_gopher_url('gopher://example.org:7070/7/search?hello%20world')!
	assert custom.port == 7070
	assert custom.item_type == `7`
	assert custom.selector == '/search'
	assert custom.query == 'hello world'

	tls := parse_gopher_url('gophers://example.org/0doc.txt')!
	assert tls.scheme == 'gophers'
	assert tls.port == 443
	assert tls.item_type == `0`
	assert tls.selector == 'doc.txt'

	tls_explicit := parse_gopher_url('gophers://example.org:70/0doc.txt')!
	assert tls_explicit.port == 70
	assert tls.item_type == `0`
	assert tls.selector == 'doc.txt'

	ipv6 := parse_gopher_url('gopher://[::1]:7070/1menu')!
	assert ipv6.host == '::1'
	assert ipv6.port == 7070
}

fn test_url_percent_codec() {
	assert percent_decode('hello%20world%2Fdoc%25')! == 'hello world/doc%'
	assert percent_encode('hello world/doc%') == 'hello%20world/doc%25'
	u := parse_gopher_url('gopher://example.org/0dir%2Fmy%20file.txt')!
	assert u.selector == 'dir/my file.txt'
	assert build_gopher_url(u.item_type, u.host, u.port, u.selector, '') == 'gopher://example.org/0dir/my%20file.txt'
}

fn url_fails(raw string) bool {
	_ := parse_gopher_url(raw) or { return true }
	return false
}

fn test_url_rejects_injection_and_bad_schemes() {
	assert url_fails('http://example.org/1')
	assert url_fails('gopher://user@example.org/1')
	assert url_fails('gopher://example.org/1a%0D%0Aevil')
	assert url_fails('gopher://example.org/7search?q%09tab')
	assert url_fails('gopher://example.org/%ZZ')
	assert url_fails('gopher://example.org:0/1')
}
