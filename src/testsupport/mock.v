// MCP-specific helpers for the end-to-end test suites.
// The Gopher / CSO / SOCKS5 / TLS mock servers live in the metif12.gopher package.
module testsupport

import os

// mcp_bin_path locates the built server executable for e2e tests.
pub fn mcp_bin_path() string {
	env := os.getenv('GOPHER_MCP_BIN')
	if env != '' {
		return env
	}
	$if windows {
		return '${@VMODROOT}/gopher-mcp.exe'
	} $else {
		return '${@VMODROOT}/gopher-mcp'
	}
}

// rpc_line builds a JSON-RPC 2.0 request for e2e tests.
pub fn rpc_line(id int, method string, params string) string {
	if params == '' {
		return '{"jsonrpc":"2.0","id":${id},"method":"${method}"}'
	}
	return '{"jsonrpc":"2.0","id":${id},"method":"${method}","params":${params}}'
}
