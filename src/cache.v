// Optional persistent disk cache for crawl results and resume state.
module main

import crypto.sha256
import json2
import os
import time

pub struct Cache {
pub:
	dir string
	ttl i64 // seconds; 0 means no expiry
}

pub struct CachedEntry {
pub mut:
	url          string
	item_type    string
	kind         string
	format       string
	content_type string
	encoding     string
	body         string     @[omitempty]
	items        []MenuItem @[omitempty]
	cso          ?CSOResult @[omitempty]
	plus_format  string     @[omitempty]
	fetched_at   i64
}

pub struct FindFrontier {
pub:
	start_url string
	queue     []FindNode
	visited   []string
	matches   []FindMatch
}

pub fn cache_key(value string) string {
	return sha256.sum(value.bytes()).hex()
}

pub fn (c Cache) path_for(url string) string {
	return os.join_path(c.dir, cache_key(url) + '.json')
}

pub fn (c Cache) valid() bool {
	return c.dir != ''
}

pub fn (c Cache) get(url string) ?CachedEntry {
	if !c.valid() || !os.exists(c.path_for(url)) {
		return none
	}
	raw := os.read_file(c.path_for(url)) or { return none }
	entry := json2.decode[CachedEntry](raw) or { return none }
	if c.ttl > 0 && time.now().unix() - entry.fetched_at > c.ttl {
		return none
	}
	return entry
}

pub fn (c Cache) put(entry CachedEntry) ! {
	if !c.valid() {
		return
	}
	os.mkdir_all(c.dir)!
	os.write_file(c.path_for(entry.url), json2.encode(entry))!
}

pub fn (c Cache) stats() !(int, i64) {
	if !c.valid() || !os.exists(c.dir) {
		return 0, 0
	}
	files := os.ls(c.dir) or { return 0, 0 }
	mut count := 0
	mut total := i64(0)
	for f in files {
		if !f.ends_with('.json') {
			continue
		}
		st := os.stat(os.join_path(c.dir, f)) or { continue }
		total += st.size
		count++
	}
	return count, total
}

pub fn (c Cache) clear() ! {
	if !c.valid() || !os.exists(c.dir) {
		return
	}
	files := os.ls(c.dir) or { return }
	for f in files {
		if f.ends_with('.json') {
			os.rm(os.join_path(c.dir, f)) or {}
		}
	}
}

fn (c Cache) frontier_path(start_url string) string {
	return os.join_path(c.dir, 'frontier-' + cache_key(start_url) + '.json')
}

pub fn (c Cache) load_frontier(start_url string) ?FindFrontier {
	if !c.valid() {
		return none
	}
	raw := os.read_file(c.frontier_path(start_url)) or { return none }
	return json2.decode[FindFrontier](raw) or { none }
}

pub fn (c Cache) save_frontier(frontier FindFrontier) ! {
	if !c.valid() {
		return
	}
	os.mkdir_all(c.dir)!
	os.write_file(c.frontier_path(frontier.start_url), json2.encode(frontier))!
}

// entry_from_result builds a cache entry from a live fetch result.
pub fn entry_from_result(res FetchResult) CachedEntry {
	mut e := CachedEntry{
		url:        res.url
		item_type:  [res.item_type].bytestr()
		kind:       res.kind
		format:     res.format
		fetched_at: time.now().unix()
	}
	if r := res.read {
		e.content_type = r.content_type
		e.encoding = r.encoding
		e.body = r.body
	} else if m := res.menu {
		e.items = m.items
	} else if cso := res.cso {
		e.cso = cso
	}
	return e
}

// result_from_entry reconstructs a FetchResult from a cached entry.
pub fn result_from_entry(e CachedEntry) FetchResult {
	mut res := FetchResult{
		url:       e.url
		item_type: e.item_type.bytes()[0]
		kind:      e.kind
		format:    e.format
	}
	if e.body != '' || e.encoding != '' {
		res.read = ReadResult{
			url:          e.url
			item_type:    res.item_type
			kind:         e.kind
			content_type: e.content_type
			encoding:     e.encoding
			body:         e.body
			truncated:    false
		}
	} else if e.items.len > 0 {
		res.menu = Menu{ items: e.items }
	} else if cso := e.cso {
		res.cso = cso
		res.format = 'cso'
	}
	return res
}
