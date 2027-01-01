// End-to-end test of the optional HTTP-to-Gopher gateway (--gateway).
module main

import metif12.gopher
import net.http
import os
import testsupport
import time

fn test_http_gateway_end_to_end() {
	mut hole := gopher.start_mock_server(false)!
	defer {
		hole.stop_server()
	}
	port := gopher.free_port() or { panic(err.msg()) }
	bin := testsupport.mcp_bin_path()
	mut proc := os.new_process(bin)
	proc.set_args(['--allow-private', '--gateway', '127.0.0.1:${port}'])
	proc.run()
	defer {
		proc.signal_kill()
		proc.wait()
		proc.close()
	}
	base := 'http://127.0.0.1:${port}/gopher?url='
	gopher_url := 'gopher%3A%2F%2F127.0.0.1%3A${hole.port_number()}%2F0%2Freadme.txt'
	deadline := time.now().add(10 * time.second)
	for time.now() < deadline {
		resp := http.fetch(http.FetchConfig{
			url:          base + gopher_url
			read_timeout: int(2 * time.second)
		}) or {
			time.sleep(100 * time.millisecond)
			continue
		}
		assert resp.status_code == 200
		assert resp.body.contains('Hello from the gopher hole!')
		json_resp := http.get('${base}${gopher_url}&format=json')!
		assert json_resp.status_code == 200
		assert json_resp.body.contains('"format":"text"')
		assert json_resp.body.contains('Hello from the gopher hole!')
		return
	}
	assert false
}
