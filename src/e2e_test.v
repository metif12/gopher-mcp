// End-to-end MCP JSON-RPC tests driving the built binary over stdio.
module main

import json2
import os
import time

struct RpcSession {
mut:
	proc &os.Process
	buf  string
}

struct RpcContent {
	text string
}

struct RpcResult {
	content  []RpcContent
	is_error bool @[json: isError]
}

struct RpcEnvelope {
	result RpcResult
}

struct RpcResourceResult {
	contents []RpcContent
}

struct RpcResourceEnvelope {
	result RpcResourceResult
}

struct RpcPromptMessage {
	content string @[raw]
}

struct RpcPromptResult {
	messages []RpcPromptMessage
}

struct RpcPromptEnvelope {
	result RpcPromptResult
}

struct TextContent {
	text string
}

fn start_rpc_session(extra_args []string) !&RpcSession {
	mut bin := os.getenv('GOPHER_MCP_BIN')
	if bin == '' {
		bin = 'C:\\Users\\MR\\Projects\\gopher-mcp\\gopher-mcp.exe'
	}
	if !os.exists(bin) {
		return error('binary not found: ${bin}; build it before running e2e tests')
	}
	mut proc := os.new_process(bin)
	mut args := extra_args.clone()
	if extra_args.len == 0 {
		args = ['--allow-private']
	}
	proc.set_args(args)
	proc.set_redirect_stdio()
	proc.run()
	return &RpcSession{ proc: proc }
}

fn (mut s RpcSession) request(payload string) !string {
	s.proc.stdin_write(payload + '\n')
	deadline := time.now().add(10 * time.second)
	for time.now() < deadline {
		chunk := s.proc.stdout_read()
		if chunk != '' {
			s.buf += chunk
		}
		if idx := s.buf.index('\n') {
			line := s.buf[..idx]
			s.buf = s.buf[idx + 1..]
			return line
		}
		time.sleep(10 * time.millisecond)
	}
	return error('timed out waiting for MCP response to ${payload}')
}

fn (mut s RpcSession) close() {
	s.proc.stdin_close()
	s.proc.wait()
	s.proc.close()
}

fn rpc_line(id int, method string, params string) string {
	if params == '' {
		return '{"jsonrpc":"2.0","id":${id},"method":"${method}"}'
	}
	return '{"jsonrpc":"2.0","id":${id},"method":"${method}","params":${params}}'
}

fn response_text(line string) !string {
	env := json2.decode[RpcEnvelope](line)!
	if env.result.content.len > 0 {
		return env.result.content[0].text
	}
	return ''
}

fn response_resource_text(line string) !string {
	env := json2.decode[RpcResourceEnvelope](line)!
	if env.result.contents.len > 0 {
		return env.result.contents[0].text
	}
	return ''
}

fn response_prompt_text(line string) !string {
	env := json2.decode[RpcPromptEnvelope](line)!
	if env.result.messages.len > 0 {
		c := json2.decode[TextContent](env.result.messages[0].content)!
		return c.text
	}
	return ''
}

fn test_mcp_stdio_end_to_end() {
	mut server := start_mock_server()!
	defer {
		server.stop_server()
	}
	mut sess := start_rpc_session([]string{}) or { panic(err.msg()) }
	defer {
		sess.close()
	}
	init_res := sess.request(rpc_line(1, 'initialize', '{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"test","version":"1.0"}}'))!
	assert init_res.contains('"id":1')
	assert init_res.contains('gopher-mcp')
	sess.proc.stdin_write('{"jsonrpc":"2.0","method":"notifications/initialized"}\n')

	list_res := sess.request(rpc_line(2, 'tools/list', '{}'))!
	for tool in [
		'gopher_fetch',
		'gopher_browse',
		'gopher_read',
		'gopher_search',
		'gopher_find',
		'gopher_info',
		'gopher_types',
	] {
		assert list_res.contains('"${tool}"'), 'missing tool ${tool}'
	}

	base := 'gopher://127.0.0.1:${server.port}/1'

	fetch_menu := response_text(sess.request(rpc_line(3, 'tools/call', '{"name":"gopher_fetch","arguments":{"url":"${base}"}}'))!)!
	assert fetch_menu.contains('/readme.txt')

	browse := response_text(sess.request(rpc_line(4, 'tools/call', '{"name":"gopher_browse","arguments":{"host":"127.0.0.1","port":${server.port},"format":"json"}}'))!)!
	assert browse.contains('"items"')
	assert browse.contains('"kind":"directory"')

	read := response_text(sess.request(rpc_line(5, 'tools/call', '{"name":"gopher_read","arguments":{"host":"127.0.0.1","port":${server.port},"selector":"/readme.txt"}}'))!)!
	assert read.contains('Hello from the gopher hole!')

	binary := response_text(sess.request(rpc_line(6, 'tools/call', '{"name":"gopher_fetch","arguments":{"url":"gopher://127.0.0.1:${server.port}/9binary.bin","format":"json"}}'))!)!
	assert binary.contains('"encoding":"base64"')
	assert binary.contains('AAEC//5EQVRB')

	search := response_text(sess.request(rpc_line(7, 'tools/call', '{"name":"gopher_search","arguments":{"host":"127.0.0.1","port":${server.port},"selector":"/search","query":"docs"}}'))!)!
	assert search.contains('Result for docs')

	find := response_text(sess.request(rpc_line(8, 'tools/call', '{"name":"gopher_find","arguments":{"url":"${base}","pattern":"treasure","max_depth":3,"format":"json"}}'))!)!
	assert find.contains('/0/nested.txt')
	assert find.contains('"visited"')

	info := response_text(sess.request(rpc_line(9, 'tools/call', '{"name":"gopher_info","arguments":{"url":"${base}plus"}}'))!)!
	assert info.contains('+VIEW:')
	assert info.contains('+ADMIN:')

	types := response_text(sess.request(rpc_line(10, 'tools/call', '{"name":"gopher_types","arguments":{}}'))!)!
	assert types.contains('Gopher+')
	assert types.contains('private_allowed=true')

	res := response_resource_text(sess.request(rpc_line(11, 'resources/read', '{"uri":"gopher://127.0.0.1:${server.port}/0readme.txt"}'))!)!
	assert res.contains('Hello from the gopher hole!')

	prompt := response_prompt_text(sess.request(rpc_line(12, 'prompts/get', '{"name":"explore-hole","arguments":{"url":"${base}"}}'))!)!
	assert prompt.contains('gopher_browse')
}

fn test_mcp_denies_private_by_default() {
	mut server := start_mock_server()!
	defer {
		server.stop_server()
	}
	mut sess := start_rpc_session(['--max-items', '20']) or { panic(err.msg()) }
	defer {
		sess.close()
	}
	_ := sess.request(rpc_line(1, 'initialize', '{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"test","version":"1.0"}}'))!
	sess.proc.stdin_write('{"jsonrpc":"2.0","method":"notifications/initialized"}\n')
	line := sess.request(rpc_line(2, 'tools/call', '{"name":"gopher_browse","arguments":{"host":"127.0.0.1","port":${server.port}}}'))!
	env := json2.decode[RpcEnvelope](line)!
	assert env.result.is_error
	assert env.result.content[0].text.contains('blocked private')
}
