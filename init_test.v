module main

import json
import os

fn test_fail_exit_code_and_report_stream_parsing() {
	defaults := parse_check_args([]) or { panic(err) }
	assert defaults.fail_exit_code == 1
	assert defaults.report_stream == 'stdout'

	remapped := parse_check_args(['--fail-exit-code', '2', '--report-stream', 'stderr']) or {
		panic(err)
	}
	assert remapped.fail_exit_code == 2
	assert remapped.report_stream == 'stderr'

	for bad in [['--fail-exit-code', '0'], ['--fail-exit-code', '-1'],
		['--fail-exit-code', '256'], ['--fail-exit-code', 'abc'],
		['--fail-exit-code'], ['--report-stream', 'file'], ['--report-stream']] {
		if _ := parse_check_args(bad) {
			assert false, 'expected ${bad} to be rejected'
		}
	}
}

fn test_init_args_write_and_generic_preset_safety() {
	opts := parse_init_args(['--preset', 'generic', '-o', 'out.json', '--force']) or { panic(err) }
	assert opts.preset == 'generic'
	assert opts.output_path == 'out.json'
	assert opts.force
	assert !opts.list_presets

	list_opts := parse_init_args(['--list-presets']) or { panic(err) }
	assert list_opts.list_presets

	if _ := preset_content('unknown-vendor') {
		assert false, 'expected unknown preset to be rejected'
	}

	// Generic preset must decode, validate, and mark all placeholder/branch-dependent checks non-critical.
	raw := preset_content('generic') or { panic(err) }
	cfg := json.decode(Config, raw) or { panic(err) }
	validate_config(cfg) or { panic(err) }
	for check in cfg.checks {
		if check.kind in diff_family_kinds || check.kind == 'file' || check.kind == 'http' {
			assert !check.critical, 'placeholder-dependent check "${check.name}" must be critical: false'
		}
		if check.kind == 'protected_paths' {
			assert 'factory-doctor.json' in check.include, 'starter protected_paths must protect factory-doctor.json'
		}
	}

	// Write, refuse overwrite without --force, overwrite with --force.
	path := os.join_path(os.temp_dir(), 'factory-doctor-init-test.json')
	os.rm(path) or {}
	defer {
		os.rm(path) or {}
	}
	write_init_config('generic', path, false) or { panic(err) }
	assert os.exists(path)
	if _ := write_init_config('generic', path, false) {
		assert false, 'expected overwrite refusal without --force'
	} else {
		assert err.msg().contains('--force')
	}
	write_init_config('generic', path, true) or { panic(err) }
}
