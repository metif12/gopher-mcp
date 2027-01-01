// End-to-end test of the Streamable HTTP MCP transport.
module main

import net
import net.http
import os
import testsupport
import time

fn free_port() !u16 {
	mut l := net.listen_tcp(.ip, '127.0.0.1:0')!
	addr := l.addr()!
	_, port := net.split_address(addr.str())!
	l.close() or {}
	return port
}

fn http_rpc(url string, payload string, session_id string) !(string, string) {
	mut headers := http.new_header(
		key:   .content_type
		value: 'application/json'
	)
	headers.add(.accept, 'application/json, text/event-stream')
	if session_id != '' {
		headers.add_custom('MCP-Session-Id', session_id) or {}
	}
	resp := http.fetch(http.FetchConfig{
		url:          url
		method:       .post
		data:         payload
		header:       headers
		read_timeout: int(10 * time.second)
	})!
	if resp.status_code == 202 {
		return '', ''
	}
	if resp.status_code != 200 {
		return error('HTTP ${resp.status_code}: ${resp.body}')
	}
	sid := resp.header.get_custom('MCP-Session-Id', http.HeaderQueryConfig{}) or { '' }
	mut body := resp.body.trim_space()
	for line in body.split_into_lines() {
		if line.starts_with('data: ') {
			body = line['data: '.len..].trim_space()
			break
		}
	}
	return body, sid
}

fn test_mcp_streamable_http_end_to_end() {
	mut gopher := testsupport.start_mock_server(false)!
	defer {
		gopher.stop_server()
	}
	port := free_port() or { panic(err.msg()) }
	mut bin := os.getenv('GOPHER_MCP_BIN')
	if bin == '' {
		bin = 'C:\\Users\\MR\\Projects\\gopher-mcp\\gopher-mcp.exe'
	}
	mut proc := os.new_process(bin)
	proc.set_args(['--allow-private', '--http', '127.0.0.1:${port}'])
	proc.run()
	defer {
		proc.signal_kill()
		proc.wait()
		proc.close()
	}
	url := 'http://127.0.0.1:${port}/mcp'
	deadline := time.now().add(10 * time.second)
	for time.now() < deadline {
		resp := http.fetch(http.FetchConfig{
			url:          url
			method:       .post
			data:         testsupport.rpc_line(1, 'initialize', '{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"http-test","version":"1.0"}}')
			header:       http.new_header(key: .content_type, value: 'application/json')
			read_timeout: int(2 * time.second)
		}) or {
			time.sleep(100 * time.millisecond)
			continue
		}
		if resp.status_code != 200 {
			time.sleep(100 * time.millisecond)
			continue
		}
		assert resp.body.contains('gopher-mcp')
		sid := resp.header.get_custom('MCP-Session-Id', http.HeaderQueryConfig{}) or { '' }
		_, _ = http_rpc(url, '{"jsonrpc":"2.0","method":"notifications/initialized"}', sid)!
		tools, _ := http_rpc(url, testsupport.rpc_line(2, 'tools/list', '{}'), sid)!
		assert tools.contains('gopher_cso')
		call := '{"name":"gopher_read","arguments":{"host":"127.0.0.1","port":${gopher.port_number()},"selector":"/readme.txt"}}'
		read, _ := http_rpc(url, testsupport.rpc_line(3, 'tools/call', call), sid)!
		assert read.contains('Hello from the gopher hole!')
		return
	}
	assert false
}
