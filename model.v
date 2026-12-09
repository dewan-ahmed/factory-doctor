module main

pub struct Config {
pub:
	version     int = 1
	concurrency int = 1
	deadline_ms int
	checks      []CheckConfig
}

pub struct CheckConfig {
pub:
	name                 string
	kind                 string
	target               string
	args                 []string
	expect_status        int    = 200
	timeout_ms           int    = 3_000
	critical             bool   = true
	expect               string = 'pass'
	working_directory    string
	headers              map[string]string
	ca_file              string
	max_files            int
	max_lines            int
	include              []string
	exclude              []string
	rules                []string
	include_untracked    bool = true
	phase                string
	min_free_mb          int
	min_free_pct         int
	max_mb               int
	max_entries          int
	max_stale_dirs       int
	stale_after_hours    int
	max_bytes            int
	warn_bytes           int
	max_file_bytes       int
	require_non_empty    bool = true
	check_fsck           bool
	check_locks          bool = true
	stale_lock_seconds   int  = 60
	max_path_length      int
	require_longpaths    bool
	forbid_prefixes      []string
	min_length           int
	match_bare_vars      bool = true
	expect_content_type  string
	expect_body_contains string
	forbid_body_contains []string
	forbid_ips           []string
	expect_ips           []string
}

pub struct CheckResult {
pub:
	name        string
	kind        string
	target      string
	expect      string
	phase       string
	status      string
	code        string
	message     string
	duration_ms i64
	critical    bool
}

pub struct Summary {
pub:
	total   int
	passed  int
	warned  int
	failed  int
	skipped int
}

pub struct Report {
pub:
	version     int    = 1
	phase       string = 'all'
	status      string
	duration_ms i64
	checks      []CheckResult
	summary     Summary
}
