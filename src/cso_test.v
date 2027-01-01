module main

import testsupport

fn test_parse_cso_bucktooth() {
	raw := '-200: 1:         email: alice@example.org\r\n' +
		'-200: 1:          name: Alice Kaiser\r\n' +
		'-200: 2:         email: bob@example.org\r\n' +
		'-200: 2:          name: Bob Smith\r\n' +
		'200:Ok.\r\n'
	res := parse_cso('cso.example.org', 105, 'kaiser', raw)
	assert res.format == 'bucktooth'
	assert res.entries.len == 2
	assert res.entries[0].index == 1
	assert res.entries[0].fields['email'] == 'alice@example.org'
	assert res.entries[0].fields['name'] == 'Alice Kaiser'
	assert res.entries[1].fields['name'] == 'Bob Smith'
	assert res.status == '200:Ok.'
	assert res.render().contains('alice@example.org')
}

fn test_parse_cso_classic() {
	raw := 'Full name: Alice Smith\r\nEmail: alice@example.org\r\n\r\n' +
		'Full name: Bob Smith\r\nEmail: bob@example.org\r\n\r\n'
	res := parse_cso('cso.example.org', 105, 'smith', raw)
	assert res.format == 'classic'
	assert res.entries.len == 2
	assert res.entries[0].fields['Full name'] == 'Alice Smith'
	assert res.entries[1].fields['Email'] == 'bob@example.org'
}

fn test_cso_query_and_dispatch() {
	mut s := testsupport.start_mock_server(false)!
	defer {
		s.stop_server()
	}
	c := Client{ policy: default_policy().with_allow_private() }
	res := c.cso_query('127.0.0.1', s.port_number(), 'alice')!
	assert res.format == 'bucktooth'
	assert res.entries.len == 2
	assert res.entries[0].fields['name'] == 'Alice alice'
	assert 'query alice' in s.seen_requests()

	fields := c.cso_query('127.0.0.1', s.port_number(), 'fields')!
	assert fields.entries.len == 1
	assert fields.entries[0].fields['name'] == 'Full name'

	by_url := c.fetch('gopher://127.0.0.1:${s.port_number()}/2/phone?bob', FetchOptions{})!
	assert by_url.format == 'cso'
	cso_res := by_url.cso or { panic('expected CSO') }
	assert cso_res.entries[0].fields['name'] == 'Alice bob'

	classic := c.cso_query('127.0.0.1', s.port_number(), 'classic')!
	assert classic.format == 'classic'
	assert classic.entries.len == 2
	assert classic.entries[0].fields['Full name'] == 'Alice Classic'
	assert classic.entries[1].fields['Email'] == 'bob@example.org'
}
