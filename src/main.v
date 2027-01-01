// gopher-mcp: RFC 1436 + Gopher+ MCP server and CLI for agents.
module main

import metif12.gopher
import mcp
import net
import os
import strconv
import time

const version = '0.1.0'

fn print_usage() {
	println('gopher-mcp ${version} - RFC 1436 / Gopher+ MCP server for agents

Usage:
  gopher-mcp [flags] [serve|browse <url>|read <url> [encoding]|search <url> <query>|find <url> <pattern>|info <url> [view]|cso <host[:port]> <query>]

Flags:
  --allow-private                allow loopback/private targets (default: deny)
  --allow-host host[:port]       allow a specific host (repeatable)
  --allow-insecure-tls           skip TLS certificate verification (testing only)
  --tls-ca <path>                PEM bundle for gophers:// certificate verification
  --socks5 host:port             route all gopher TCP connections through a SOCKS5 proxy (e.g. Tor)
  --cache-dir <path>             persistent crawl cache and resume state
  --cache-ttl-s <seconds>        cache entry lifetime (default 300; 0 = no expiry)
  --http <addr>                  serve Streamable HTTP instead of stdio
  --gateway <addr>               also serve an HTTP-to-Gopher gateway at /gopher
  --connect-timeout-ms <ms>      connect timeout (default 5000)
  --read-timeout-ms <ms>         read timeout (default 10000)
  --max-bytes <n>                max body bytes (default 262144)
  --max-items <n>                max menu lines (default 500)
  --max-depth <n>                max crawl depth (default 3)
  --max-nodes <n>                max crawl nodes (default 100)
  --help, --version              show help or version
')
}

fn apply_env(p gopher.Policy) {
	if p.allow_private {
		os.setenv('GOPHER_MCP_ALLOW_PRIVATE', '1', true)
	}
	if p.allow_hosts.len > 0 {
		os.setenv('GOPHER_MCP_ALLOW_HOSTS', p.allow_hosts.join(','), true)
	}
	os.setenv('GOPHER_MCP_CONNECT_TIMEOUT_MS', p.connect_timeout.milliseconds().str(), true)
	os.setenv('GOPHER_MCP_READ_TIMEOUT_MS', p.read_timeout.milliseconds().str(), true)
	os.setenv('GOPHER_MCP_MAX_BYTES', p.max_bytes.str(), true)
	os.setenv('GOPHER_MCP_MAX_ITEMS', p.max_menu_lines.str(), true)
	os.setenv('GOPHER_MCP_MAX_DEPTH', p.max_depth.str(), true)
	os.setenv('GOPHER_MCP_MAX_NODES', p.max_nodes.str(), true)
	if p.tls_insecure {
		os.setenv('GOPHER_MCP_TLS_INSECURE', '1', true)
	}
	if p.tls_ca != '' {
		os.setenv('GOPHER_MCP_TLS_CA', p.tls_ca, true)
	}
	if p.socks5 != '' {
		os.setenv('GOPHER_MCP_SOCKS5', p.socks5, true)
	}
	if p.cache_dir != '' {
		os.setenv('GOPHER_MCP_CACHE_DIR', p.cache_dir, true)
		os.setenv('GOPHER_MCP_CACHE_TTL_S', p.cache_ttl_s.str(), true)
	}
}

fn main() {
	mut p := gopher.policy_from_env()
	mut http_addr := ''
	mut gateway_addr := ''
	mut positional := []string{}
	args := os.args[1..]
	for i := 0; i < args.len; i++ {
		a := args[i]
		has_val := i + 1 < args.len
		val := if has_val { args[i + 1] } else { '' }
		if a == '--allow-private' {
			p = p.with_allow_private()
		} else if a == '--allow-host' && has_val {
			p.allow_hosts << val.to_lower()
			i++
		} else if a == '--allow-insecure-tls' {
			p.tls_insecure = true
		} else if a == '--tls-ca' && has_val {
			p.tls_ca = val
			i++
		} else if a == '--socks5' && has_val {
			p.socks5 = val
			i++
		} else if a == '--cache-dir' && has_val {
			p.cache_dir = val
			i++
		} else if a == '--cache-ttl-s' && has_val {
			p.cache_ttl_s = i64_opt(val, p.cache_ttl_s)
			i++
		} else if a == '--http' && has_val {
			http_addr = val
			i++
		} else if a == '--gateway' && has_val {
			gateway_addr = val
			i++
		} else if a == '--connect-timeout-ms' && has_val {
			p.connect_timeout = time_ms(val, p.connect_timeout)
			i++
		} else if a == '--read-timeout-ms' && has_val {
			p.read_timeout = time_ms(val, p.read_timeout)
			i++
		} else if a == '--max-bytes' && has_val {
			p.max_bytes = int_opt(val, p.max_bytes)
			i++
		} else if a == '--max-items' && has_val {
			p.max_menu_lines = int_opt(val, p.max_menu_lines)
			i++
		} else if a == '--max-depth' && has_val {
			p.max_depth = int_opt(val, p.max_depth)
			i++
		} else if a == '--max-nodes' && has_val {
			p.max_nodes = int_opt(val, p.max_nodes)
			i++
		} else if a == '--help' || a == '-h' {
			print_usage()
			return
		} else if a == '--version' || a == '-v' {
			println(version)
			return
		} else if a.starts_with('-') {
			eprintln('unknown flag: ${a}')
			exit(2)
		} else {
			positional << a
		}
	}
	apply_env(p)
	cmd := if positional.len > 0 { positional[0] } else { 'serve' }
	if cmd == 'serve' && gateway_addr != '' && http_addr == '' {
		spawn serve_stdio_mcp()
		run_gateway(gateway_addr, p)
		return
	}
	if gateway_addr != '' {
		spawn run_gateway(gateway_addr, p)
	}
	c := if p.cache_dir != '' {
		gopher.Client{ policy: p, cache: gopher.Cache{ dir: p.cache_dir, ttl: p.cache_ttl_s } }
	} else {
		gopher.Client{ policy: p }
	}
	match cmd {
		'serve' {
			if http_addr != '' {
				serve_http_mcp(http_addr)
			} else {
				serve_stdio_mcp()
			}
		}
		'browse', 'read', 'search', 'find', 'info', 'cso' {
			run_cli(cmd, positional[1..], c)
		}
		else {
			eprintln('unknown command: ${cmd}')
			print_usage()
			exit(2)
		}
	}
}

fn new_mcp_server() mcp.Server {
	mut server := mcp.new_server(
		name:         'gopher-mcp'
		version:      version
		description:  'RFC 1436 and Gopher+ gopher hole browsing, reading and searching for agents'
		instructions: 'Use gopher_browse for directories, gopher_read for text/binary files, gopher_search for type-7 search servers, gopher_find for crawling, gopher_info for Gopher+ metadata, and gopher_fetch for any gopher:// URL.'
	)
	register_tools(mut server) or {
		eprintln('failed to register tools: ${err.msg()}')
		exit(1)
	}
	return server
}

fn serve_stdio_mcp() {
	mut server := new_mcp_server()
	server.serve_stdio() or {
		eprintln('stdio server error: ${err.msg()}')
		exit(1)
	}
}

fn serve_http_mcp(addr string) {
	mut server := new_mcp_server()
	server.serve_http(addr) or {
		eprintln('http server error: ${err.msg()}')
		exit(1)
	}
}

fn run_cli(cmd string, rest []string, c gopher.Client) {
	if rest.len == 0 {
		eprintln('${cmd} requires a gopher:// URL')
		exit(2)
	}
	url := rest[0]
	match cmd {
		'browse' {
			res := c.fetch(url, gopher.FetchOptions{}) or { die(err.msg()) }
			println(render_fetch(res, 'text', 0))
		}
		'read' {
			encoding := if rest.len > 1 { rest[1] } else { 'auto' }
			res := c.fetch(url, gopher.FetchOptions{ encoding: encoding }) or { die(err.msg()) }
			println(render_fetch(res, 'text', 0))
		}
		'search' {
			if rest.len < 2 {
				eprintln('search requires <url> <query>')
				exit(2)
			}
			res := c.fetch(url, gopher.FetchOptions{ query: rest[1] }) or { die(err.msg()) }
			println(render_fetch(res, 'text', 0))
		}
		'find' {
			if rest.len < 2 {
				eprintln('find requires <url> <pattern>')
				exit(2)
			}
			res := c.find(url, rest[1], gopher.FindOptions{}) or { die(err.msg()) }
			println(render_find(res))
		}
		'info' {
			res := c.fetch(url, gopher.FetchOptions{
				gopher_plus: true
				view:        if rest.len > 1 { rest[1] } else { '' }
			}) or { die(err.msg()) }
			println(render_fetch(res, 'text', 0))
		}
		'cso' {
			if rest.len < 2 {
				eprintln('cso requires <host[:port]> <query>')
				exit(2)
			}
			host, port := net.split_address(rest[0]) or { die(err.msg()) }
			p := if port == 0 { u16(70) } else { port }
			cso := c.cso_query(host, p, rest[1]) or { die(err.msg()) }
			println(cso.render())
		}
		else {}
	}
}

@[noreturn]
fn die(msg string) {
	eprintln('error: ${msg}')
	exit(1)
}

fn int_opt(s string, fallback int) int {
	return strconv.atoi(s) or { fallback }
}

fn i64_opt(s string, fallback i64) i64 {
	return strconv.parse_int(s, 10, 64) or { fallback }
}

fn time_ms(s string, fallback time.Duration) time.Duration {
	ms := strconv.atoi(s) or { return fallback }
	if ms <= 0 {
		return fallback
	}
	return time.Duration(ms) * time.millisecond
}
