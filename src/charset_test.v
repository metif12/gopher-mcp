module main

fn test_charset_decoding() {
	text, enc := decode_charset('hello', 'utf8')!
	assert text == 'hello' && enc == 'utf8'

	text2, enc2 := decode_charset('caf\xe9', 'latin1')!
	assert text2 == 'café' && enc2 == 'latin1'

	text3, enc3 := decode_charset('10\x80', 'cp1252')!
	assert text3 == '10€' && enc3 == 'cp1252'

	text4, enc4 := decode_charset('\xdb\xc4\xb3', 'cp437')!
	assert text4 == '█─│' && enc4 == 'cp437'

	text5, enc5 := decode_charset('caf\xe9', 'auto')!
	assert text5 == 'café' && enc5 == 'cp1252'

	decode_charset('x', 'koi8-r') or { assert err.msg().contains('unknown encoding') }
}

fn test_magic_mime_detection() {
	assert detect_mime('\x89PNG\r\n\x1a\nDATA') == 'image/png'
	assert detect_mime('GIF89aDATA') == 'image/gif'
	assert detect_mime('\xff\xd8\xff\xe0DATA') == 'image/jpeg'
	assert detect_mime('%PDF-1.4') == 'application/pdf'
	assert detect_mime('PK\x03\x04DATA') == 'application/zip'
	assert detect_mime('\x1f\x8bDATA') == 'application/gzip'
	assert detect_mime('\x7fELFDATA') == 'application/x-elf'
	assert detect_mime('MZDATA') == 'application/x-dosexec'
	assert detect_mime('OggSDATA') == 'audio/ogg'
	assert detect_mime('RIFFxxxxWAVEfmt ') == 'audio/wav'
	assert detect_mime('ID3xxxx') == 'audio/mpeg'
	assert detect_mime('plain utf8 text') == 'text/plain'
	assert detect_mime('\x00\x01\x02\xff') == ''
}
