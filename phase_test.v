module main

import os

fn test_effective_phase_defaults_and_overrides() {
	assert effective_phase(CheckConfig{ kind: 'http' }) == 'preflight'
	assert effective_phase(CheckConfig{ kind: 'command' }) == 'preflight'
	assert effective_phase(CheckConfig{ kind: 'file' }) == 'preflight'
	assert effective_phase(CheckConfig{ kind: 'diff' }) == 'postflight'
	assert effective_phase(CheckConfig{ kind: 'test_integrity' }) == 'postflight'
	assert effective_phase(CheckConfig{ kind: 'protected_paths' }) == 'postflight'
	assert effective_phase(CheckConfig{ kind: 'command', phase: 'any' }) == 'any'
	assert effective_phase(CheckConfig{ kind: 'diff', phase: 'preflight' }) == 'preflight'
}

fn test_phase_validation_and_arg_parsing() {
	validate_config(Config{
		checks: [
			CheckConfig{
				name:   'ok-any'
				kind:   'file'
				target: '.'
				phase:  'any'
			},
		]
	}) or { assert false, err.msg() }

	if _ := validate_config(Config{
		checks: [
			CheckConfig{
				name:   'bad-phase'
				kind:   'file'
				target: '.'
				phase:  'midflight'
			},
		]
	})
	{
		assert false, 'expected invalid phase to fail validation'
	}

	opts := parse_check_args(['--phase', 'postflight', '--json']) or {
		assert false, err.msg()
		return
	}
	assert opts.phase == 'postflight'
	assert opts.format == 'json'

	all_opts := parse_check_args(['--phase', 'all']) or {
		assert false, err.msg()
		return
	}
	assert all_opts.phase == 'all'
	if _ := parse_check_args(['--phase', 'midflight']) {
		assert false, 'expected invalid --phase value to be rejected'
	}
	if _ := parse_check_args(['--phase']) {
		assert false, 'expected missing --phase value to be rejected'
	}
}

fn test_filter_checks_by_phase_and_report_fields() {
	cfg := Config{
		checks: [
			CheckConfig{
				name:   'pre-only'
				kind:   'file'
				target: os.temp_dir()
			},
			CheckConfig{
				name:      'post-only'
				kind:      'diff'
				target:    'main'
				max_lines: 10
			},
			CheckConfig{
				name:   'both'
				kind:   'file'
				target: os.temp_dir()
				phase:  'any'
			},
		]
	}

	// Empty phase keeps all checks.
	all_cfg := filter_checks_by_phase(cfg, '') or { panic(err) }
	assert all_cfg.checks.len == 3

	// Preflight includes default preflight + any.
	pre_cfg := filter_checks_by_phase(cfg, 'preflight') or { panic(err) }
	assert pre_cfg.checks.map(it.name) == ['pre-only', 'both']

	// Postflight includes default postflight + any.
	post_cfg := filter_checks_by_phase(cfg, 'postflight') or { panic(err) }
	assert post_cfg.checks.map(it.name) == ['post-only', 'both']

	// Running preflight sets per-check phases and defaults Report.phase to "all".
	report := run_checks(pre_cfg)
	assert report.phase == 'all'
	assert report.checks.len == 2
	assert report.checks[0].phase == 'preflight'
	assert report.checks[1].phase == 'any'

	// Zero matching checks returns an error (exits 2 in CLI).
	pre_only_cfg := Config{
		checks: [
			CheckConfig{
				name:   'pre-only'
				kind:   'file'
				target: os.temp_dir()
			},
		]
	}
	if _ := filter_checks_by_phase(pre_only_cfg, 'postflight') {
		assert false, 'expected zero matching checks to return an error'
	} else {
		assert err.msg().contains('no checks match phase "postflight"')
	}
}
