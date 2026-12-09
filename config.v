module main

import json
import os

const diff_family_kinds = ['diff', 'test_integrity', 'protected_paths']
const test_integrity_rules = ['deleted_tests', 'skip_markers', 'focus_markers', 'suppressions',
	'assertion_drop']

fn load_config(path string) !Config {
	content := os.read_file(path)!
	config := json.decode(Config, content)!
	validate_config(config)!
	return config
}

fn validate_config(config Config) ! {
	if config.version != 1 {
		return error('unsupported config version ${config.version}; expected 1')
	}
	if config.checks.len == 0 {
		return error('config must contain at least one check')
	}
	if config.concurrency < 1 {
		return error('concurrency must be at least 1')
	}
	if config.deadline_ms < 0 {
		return error('deadline_ms must not be negative')
	}
	for index, check in config.checks {
		if check.name.trim_space() == '' {
			return error('check ${index + 1} is missing a name')
		}
		if check.kind !in ['http', 'command', 'git_remote', 'file', 'env', 'tcp', 'dns', 'diff',
			'test_integrity', 'protected_paths', 'disk', 'directory_budget', 'instruction_budget',
			'git_health', 'secret_refs'] {
			return error('check "${check.name}" has unsupported kind "${check.kind}"')
		}
		if check.phase != '' && check.phase !in ['preflight', 'postflight', 'any'] {
			return error('check "${check.name}" phase must be "preflight", "postflight", or "any"')
		}
		if check.kind == 'diff' && check.max_files < 1 && check.max_lines < 1 {
			return error('check "${check.name}" diff requires max_files or max_lines')
		}
		if check.kind == 'diff' && check.target.starts_with('-') {
			return error('check "${check.name}" diff target must be a git ref')
		}
		if check.kind == 'test_integrity' && check.target.starts_with('-') {
			return error('check "${check.name}" test_integrity target must be a git ref')
		}
		if check.kind == 'protected_paths' && check.target.starts_with('-') {
			return error('check "${check.name}" protected_paths target must be a git ref')
		}
		if check.kind == 'protected_paths' && check.include.len == 0 {
			return error('check "${check.name}" protected_paths requires non-empty include')
		}
		if check.kind != 'test_integrity' && check.rules.len > 0 {
			return error('check "${check.name}" rules are only supported for test_integrity checks')
		}
		if check.kind == 'test_integrity' {
			for rule in check.rules {
				if rule !in test_integrity_rules {
					return error('check "${check.name}" has unsupported test_integrity rule "${rule}"')
				}
			}
		}
		if check.kind != 'disk' && (check.min_free_mb != 0 || check.min_free_pct != 0) {
			return error('check "${check.name}" min_free_mb and min_free_pct are only supported for disk checks')
		}
		if check.kind == 'disk' {
			if check.min_free_mb < 0 {
				return error('check "${check.name}" disk min_free_mb must not be negative')
			}
			if check.min_free_pct < 0 || check.min_free_pct > 99 {
				return error('check "${check.name}" disk min_free_pct must be between 1 and 99')
			}
			if check.min_free_mb == 0 && check.min_free_pct == 0 {
				return error('check "${check.name}" disk requires min_free_mb or min_free_pct')
			}
		}
		if check.kind != 'directory_budget' && (check.max_mb != 0
			|| check.max_entries != 0 || check.max_stale_dirs != 0
			|| check.stale_after_hours != 0) {
			return error('check "${check.name}" max_mb, max_entries, max_stale_dirs, and stale_after_hours are only supported for directory_budget checks')
		}
		if check.kind == 'directory_budget' {
			if check.max_mb < 0 || check.max_entries < 0 || check.max_stale_dirs < 0
				|| check.stale_after_hours < 0 {
				return error('check "${check.name}" directory_budget limits must not be negative')
			}
			if (check.max_stale_dirs > 0) != (check.stale_after_hours > 0) {
				return error('check "${check.name}" directory_budget requires both max_stale_dirs and stale_after_hours together')
			}
			if check.max_mb == 0 && check.max_entries == 0 && check.max_stale_dirs == 0 {
				return error('check "${check.name}" directory_budget requires max_mb, max_entries, or max_stale_dirs with stale_after_hours')
			}
		}
		if check.kind != 'instruction_budget'
			&& (check.max_bytes != 0 || check.warn_bytes != 0 || check.max_file_bytes != 0) {
			return error('check "${check.name}" max_bytes, warn_bytes, and max_file_bytes are only supported for instruction_budget checks')
		}
		if check.kind == 'instruction_budget' {
			if check.include.len == 0 {
				return error('check "${check.name}" instruction_budget requires non-empty include')
			}
			if check.max_bytes < 0 || check.warn_bytes < 0 || check.max_file_bytes < 0 {
				return error('check "${check.name}" instruction_budget byte limits must not be negative')
			}
			if check.max_bytes == 0 && check.warn_bytes == 0 && check.max_file_bytes == 0 {
				return error('check "${check.name}" instruction_budget requires max_bytes, warn_bytes, or max_file_bytes')
			}
			if check.max_bytes > 0 && check.warn_bytes >= check.max_bytes {
				return error('check "${check.name}" instruction_budget warn_bytes must be less than max_bytes')
			}
		}
		if check.kind != 'git_health' && (check.check_fsck
			|| check.max_path_length != 0 || check.require_longpaths
			|| check.stale_lock_seconds != 60) {
			return error('check "${check.name}" check_fsck, stale_lock_seconds, max_path_length, and require_longpaths are only supported for git_health checks')
		}
		if check.kind == 'git_health' && (check.max_path_length < 0 || check.stale_lock_seconds < 0) {
			return error('check "${check.name}" git_health max_path_length and stale_lock_seconds must not be negative')
		}
		if check.kind !in ['env', 'secret_refs']
			&& (check.forbid_prefixes.len > 0 || check.min_length != 0) {
			return error('check "${check.name}" forbid_prefixes and min_length are only supported for env and secret_refs checks')
		}
		if check.kind != 'secret_refs' && !check.match_bare_vars {
			return error('check "${check.name}" match_bare_vars is only supported for secret_refs checks')
		}
		if check.min_length < 0 {
			return error('check "${check.name}" min_length must not be negative')
		}
		if check.kind != 'http' && (check.expect_content_type != ''
			|| check.expect_body_contains != ''
			|| check.forbid_body_contains.len > 0) {
			return error('check "${check.name}" expect_content_type, expect_body_contains, and forbid_body_contains are only supported for http checks')
		}
		if check.kind != 'dns' && (check.forbid_ips.len > 0 || check.expect_ips.len > 0) {
			return error('check "${check.name}" forbid_ips and expect_ips are only supported for dns checks')
		}
		if check.kind == 'dns' {
			for raw in check.forbid_ips {
				parse_ip_or_cidr(raw) or {
					return error('check "${check.name}" invalid forbid_ips entry: ${err.msg()}')
				}
			}
			for raw in check.expect_ips {
				parse_ip_or_cidr(raw) or {
					return error('check "${check.name}" invalid expect_ips entry: ${err.msg()}')
				}
			}
		}
		validate_check_fields('check "${check.name}"', check)!
	}
}

fn validate_check_fields(label string, check CheckConfig) ! {
	if check.target.trim_space() == '' {
		return error('${label} is missing a target')
	}
	if check.timeout_ms < 1 {
		return error('${label} timeout_ms must be positive')
	}
	if check.expect !in ['pass', 'fail'] {
		return error('${label} expect must be "pass" or "fail"')
	}
	if check.expect == 'fail' && denial_codes(check.kind).len == 0 {
		return error('${label} expect "fail" is not supported for ${check.kind} checks')
	}
	if check.kind == 'http' && check.expect_status !in 100..600 {
		return error('${label} expect_status must be an HTTP status code')
	}
	if check.kind != 'http' && (check.headers.len > 0 || check.ca_file != '') {
		return error('${label} headers and ca_file are only supported for http checks')
	}
	if check.kind == 'http' {
		validate_http_headers(check.headers) or { return error('${label} ${err.msg()}') }
		if check.headers.len > 0 && !check.target.to_lower().starts_with('https://') {
			return error('${label} headers require an https:// target')
		}
		if check.ca_file != '' {
			validate_ca_file(check.ca_file) or { return error('${label} ${err.msg()}') }
		}
	}
	validate_network_check(check.kind, check.target, check.args) or {
		return error('${label} ${err.msg()}')
	}
}

fn effective_phase(check CheckConfig) string {
	if check.phase != '' {
		return check.phase
	}
	if check.kind in diff_family_kinds {
		return 'postflight'
	}
	if check.kind == 'instruction_budget' {
		return 'any'
	}
	return 'preflight'
}

fn validate_phase_filter(phase string) ! {
	if phase !in ['preflight', 'postflight', 'all'] {
		return error('--phase must be "preflight", "postflight", or "all"')
	}
}

fn filter_checks_by_phase(config Config, phase string) !Config {
	if phase == '' || phase == 'all' {
		return config
	}
	validate_phase_filter(phase)!
	mut matched := []CheckConfig{}
	for check in config.checks {
		ep := effective_phase(check)
		if ep == phase || ep == 'any' {
			matched << check
		}
	}
	if matched.len == 0 {
		return error('no checks match phase "${phase}"')
	}
	return Config{
		...config
		checks: matched
	}
}

fn validate_ca_file(path string) ! {
	$if windows {
		return error('ca_file is not supported on Windows; add the CA to the Windows certificate store')
	}
	if !os.is_file(path) || !os.is_readable(path) {
		return error('ca_file is not a readable file')
	}
	content := os.read_file(path) or { return error('ca_file is not a readable file') }
	if !content.contains('-----BEGIN CERTIFICATE-----') {
		return error('ca_file does not contain a PEM certificate')
	}
}
