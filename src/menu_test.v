module main

fn test_parse_menu_types_and_defaults() {
	raw := '1About\t/about\texample.org\t70\r\n' +
		'0readme.txt\t/readme.txt\t\t\r\n' +
		'0..Dot title\t/dot\texample.org\t7070\r\n' +
		'7Search\t/search\texample.org\t70\t!\t1\r\n' +
		'8Telnet\t/telnet\texample.org\t23\r\n' +
		'9binary\t/bin\texample.org\t70\r\n' +
		'.\r\n'
	menu := parse_menu(raw, 'fallback.org', 70, 100)!
	assert !menu.truncated
	assert menu.items.len == 6
	assert menu.items[0].type_char == `1`
	assert menu.items[0].kind == 'directory'
	assert menu.items[0].url == 'gopher://example.org/1/about'
	assert menu.items[1].host == 'fallback.org'
	assert menu.items[1].port == 70
	assert menu.items[2].name == '.Dot title'
	assert menu.items[2].type_char == `0`
	assert menu.items[2].port == 7070
	assert menu.items[3].kind == 'search'
	assert menu.items[3].extra == '!\t1'
	assert menu.items[4].kind == 'terminal'
	assert menu.items[5].kind == 'binary'
	assert type_kind(`h`) == 'html'
	assert type_kind(`i`) == 'info'
	assert type_label(`i`) == 'Informational text'
	assert type_kind(`+`) == 'redundant'
	assert type_kind(`3`) == 'error'
	assert type_kind(`2`) == 'phonebook'
	assert type_kind(`z`) == 'unknown'
	assert mime_for_type(`g`) == 'image/gif'
	assert type_label(`7`) == 'Search server'
}

fn test_parse_menu_truncation() {
	menu := parse_menu('0one\t/one\tex.org\t70\r\n0two\t/two\tex.org\t70\r\n', 'ex.org', 70, 100)!
	assert menu.items.len == 2
	assert menu.truncated
	limited := parse_menu('0one\t/one\tex.org\t70\r\n0two\t/two\tex.org\t70\r\n.\r\n', 'ex.org', 70, 1)!
	assert limited.items.len == 1
	assert limited.truncated
}

fn test_parse_plus_blocks() {
	raw := '+\tOK\r\n' +
		'+VIEW:\r\n' +
		'1\tText\t/readme.txt\t127.0.0.1\t70\r\n' +
		'..Dot line\r\n' +
		'.\r\n' +
		'+ADMIN:\r\n' +
		'Admin: test\r\n' +
		'.\r\n' +
		'.\r\n'
	res := parse_plus(raw, 100, 'ex.org', 70)!
	assert res.status == `+`
	assert res.message == 'OK'
	assert res.blocks.len == 2
	assert res.blocks[0].name == '+VIEW:'
	assert res.blocks[0].lines.len == 2
	assert res.blocks[0].lines[1] == '.Dot line'
	assert res.blocks[1].name == '+ADMIN:'
	assert !res.truncated

	rich := '+\tOK\r\n' +
		'+INFO:\r\n' +
		'0Doc\t/doc\tex.org\t70\t!\t1\t$\ttext/plain\r\n' +
		'+VIEWS:\r\n' +
		'  text/plain: <10k>\r\n' +
		'.\r\n' +
		'+AUTH:\r\n' +
		'kerberos\trealm=EXAMPLE.ORG\r\n' +
		'Admin: none\r\n' +
		'.\r\n' +
		'.\r\n'
	rp := parse_plus(rich, 100, 'ex.org', 70)!
	assert rp.info_items.len == 1
	assert rp.info_items[0].item.name == 'Doc'
	assert rp.info_items[0].attrs['!'] == '1'
	assert rp.info_items[0].attrs['$'] == 'text/plain'
	assert rp.info_items[0].blocks.len == 1
	assert rp.info_items[0].blocks[0].name == '+VIEWS:'
	assert rp.auth.len == 2
	assert rp.auth[0].scheme == 'kerberos'
	assert rp.auth[0].details == 'realm=EXAMPLE.ORG'
	assert rp.auth[1].scheme == 'Admin'

	fallback := parse_plus('!\tnot Gopher+\r\n', 100, 'ex.org', 70)!
	assert fallback.status == `!`
	assert fallback.message == 'not Gopher+'
	assert fallback.blocks.len == 0
}

fn test_pattern_match_and_render() {
	assert pattern_match('treasure', 'Hidden TREASURE map')
	assert pattern_match('hid*map', 'Hidden treasure map')
	assert pattern_match('*.txt', 'readme.txt')
	assert !pattern_match('*.txt', 'readme.bin')
	assert pattern_match('', 'anything')

	menu := parse_menu('0readme.txt\t/readme.txt\tex.org\t70\r\n.\r\n', 'ex.org', 70, 100)!
	text := render_menu(menu, 0, true)
	assert text.contains('Text file')
	assert text.contains('gopher://ex.org/0/readme.txt')
}
