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
			'test_integrity', 'protected_paths'] {
			return error('check "${check.name}" has unsupported kind "${check.kind}"')
		}
		if check.target.trim_space() == '' {
			return error('check "${check.name}" is missing a target')
		}
		if check.timeout_ms < 1 {
			return error('check "${check.name}" timeout_ms must be positive')
		}
		if check.expect !in ['pass', 'fail'] {
			return error('check "${check.name}" expect must be "pass" or "fail"')
		}
		if check.expect == 'fail' && denial_codes(check.kind).len == 0 {
			return error('check "${check.name}" expect "fail" is not supported for ${check.kind} checks')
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
		if check.kind == 'http' && check.expect_status !in 100..600 {
			return error('check "${check.name}" expect_status must be an HTTP status code')
		}
		if check.kind != 'http' && (check.headers.len > 0 || check.ca_file != '') {
			return error('check "${check.name}" headers and ca_file are only supported for http checks')
		}
		if check.kind == 'http' {
			validate_http_headers(check.headers) or {
				return error('check "${check.name}" ${err.msg()}')
			}
			if check.headers.len > 0 && !check.target.to_lower().starts_with('https://') {
				return error('check "${check.name}" headers require an https:// target')
			}
			if check.ca_file != '' {
				validate_ca_file(check.ca_file) or {
					return error('check "${check.name}" ${err.msg()}')
				}
			}
		}
		validate_network_check(check.kind, check.target, check.args) or {
			return error('check "${check.name}" ${err.msg()}')
		}
	}
}

fn effective_phase(check CheckConfig) string {
	if check.phase != '' {
		return check.phase
	}
	if check.kind in diff_family_kinds {
		return 'postflight'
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
