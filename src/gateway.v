// Optional HTTP-to-Gopher gateway (--gateway <addr>), independent of MCP.
module main

import metif12.gopher
import net.http
import strings

pub struct GatewayHandler {
	policy gopher.Policy
}

fn query_value(raw_url string, key string) string {
	parts := raw_url.split('?')
	if parts.len < 2 {
		return ''
	}
	for pair in parts[1].split('&') {
		kv := pair.split_nth('=', 2)
		if kv.len == 2 && kv[0] == key {
			return gopher.percent_decode(kv[1].replace('+', ' ')) or { return '' }
		}
	}
	return ''
}

fn gateway_response(status int, body string, content_type string) http.Response {
	mut h := http.new_header(key: .content_type, value: content_type)
	h.add(.accept, '*/*')
	return http.Response{
		status_code: status
		body:        body
		header:      h
	}
}

pub fn (mut h GatewayHandler) handle(req http.Request) http.Response {
	path := req.url.all_before('?')
	if path != '/gopher' && path != '/gopher/' {
		return gateway_response(404, 'usage: GET /gopher?url=gopher://host/1selector&format=text|json\n',
			'text/plain; charset=utf-8')
	}
	raw_url := query_value(req.url, 'url')
	if raw_url == '' {
		return gateway_response(400, 'missing url parameter\n', 'text/plain; charset=utf-8')
	}
	mut format := query_value(req.url, 'format')
	if format != '' && format != 'text' && format != 'json' {
		return gateway_response(400, 'format must be text or json\n', 'text/plain; charset=utf-8')
	}
	if format == '' {
		format = 'text'
	}
	c := gopher.Client{ policy: h.policy }
	res := c.fetch(raw_url, gopher.FetchOptions{}) or {
		return gateway_response(502, 'gopher error: ${err.msg()}\n', 'text/plain; charset=utf-8')
	}
	if format == 'json' {
		return gateway_response(200, render_fetch(res, 'json', 0), 'application/json')
	}
	mut b := strings.Builder{}
	b.write_string(render_fetch(res, 'text', 0))
	return gateway_response(200, b.str(), 'text/plain; charset=utf-8')
}

pub fn run_gateway(addr string, policy gopher.Policy) {
	mut handler := GatewayHandler{ policy: policy }
	mut srv := &http.Server{
		addr:                 addr
		handler:              handler
		show_startup_message: false
	}
	srv.listen_and_serve()
}
