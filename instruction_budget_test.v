module main

import os
import time

fn test_instruction_budget_pass_warn_fail_and_empty() {
	tmp := os.join_path(os.temp_dir(), 'fd_instbudget_${time.now().unix_nano()}')
	os.mkdir_all(os.join_path(tmp, '.rules')) or { panic(err) }
	defer {
		os.rmdir_all(tmp) or {}
	}

	os.write_file(os.join_path(tmp, 'AGENTS.md'), 'x'.repeat(600)) or { panic(err) }
	os.write_file(os.join_path(tmp, '.rules', 'style.md'), 'y'.repeat(500)) or { panic(err) }

	// Pass under both warn and max.
	pass_res := run_check(CheckConfig{
		name:       'Prompt budget ok'
		kind:       'instruction_budget'
		target:     tmp
		include:    ['AGENTS.md', '.rules/**/*.md']
		warn_bytes: 1500
		max_bytes:  2000
	})
	assert pass_res.status == 'pass'
	assert pass_res.code == 'ok'
	assert pass_res.phase == 'any'

	// Warn when between warn_bytes and max_bytes even with critical: true.
	warn_res := run_check(CheckConfig{
		name:       'Prompt budget warn'
		kind:       'instruction_budget'
		target:     tmp
		include:    ['AGENTS.md', '.rules/**/*.md']
		warn_bytes: 1000
		max_bytes:  2000
		critical:   true
	})
	assert warn_res.status == 'warn'
	assert warn_res.code == 'budget_warning'
	assert warn_res.message.contains('AGENTS.md')

	// Fail when total exceeds max_bytes.
	fail_res := run_check(CheckConfig{
		name:      'Prompt budget fail'
		kind:      'instruction_budget'
		target:    tmp
		include:   ['AGENTS.md', '.rules/**/*.md']
		max_bytes: 1000
	})
	assert fail_res.status == 'fail'
	assert fail_res.code == 'budget_exceeded'

	// Fail when single file exceeds max_file_bytes.
	single_fail := run_check(CheckConfig{
		name:           'Single file too large'
		kind:           'instruction_budget'
		target:         tmp
		include:        ['AGENTS.md', '.rules/**/*.md']
		max_file_bytes: 550
	})
	assert single_fail.status == 'fail'
	assert single_fail.code == 'file_too_large'
	assert single_fail.message.contains('AGENTS.md')

	// Fail on empty instruction file when require_non_empty is true.
	os.write_file(os.join_path(tmp, '.rules', 'empty.md'), '') or { panic(err) }
	empty_fail := run_check(CheckConfig{
		name:      'Empty rule file'
		kind:      'instruction_budget'
		target:    tmp
		include:   ['.rules/**/*.md']
		max_bytes: 5000
	})
	assert empty_fail.status == 'fail'
	assert empty_fail.code == 'empty_instruction_file'

	// No matched files fails when require_non_empty is true, passes when false.
	none_fail := run_check(CheckConfig{
		name:      'No rules found'
		kind:      'instruction_budget'
		target:    tmp
		include:   ['nonexistent/**/*.md']
		max_bytes: 5000
	})
	assert none_fail.status == 'fail'
	assert none_fail.code == 'no_instructions_found'

	none_pass := run_check(CheckConfig{
		name:              'Optional rules'
		kind:              'instruction_budget'
		target:            tmp
		include:           ['nonexistent/**/*.md']
		max_bytes:         5000
		require_non_empty: false
	})
	assert none_pass.status == 'pass'
}

fn test_instruction_budget_validation() {
	// Missing include.
	if _ := validate_config(Config{
		checks: [
			CheckConfig{
				name:      'missing include'
				kind:      'instruction_budget'
				target:    '.'
				max_bytes: 1000
			},
		]
	})
	{
		assert false, 'expected include required error'
	}

	// warn_bytes >= max_bytes.
	if _ := validate_config(Config{
		checks: [
			CheckConfig{
				name:       'bad warn'
				kind:       'instruction_budget'
				target:     '.'
				include:    ['AGENTS.md']
				warn_bytes: 2000
				max_bytes:  1000
			},
		]
	})
	{
		assert false, 'expected warn_bytes < max_bytes error'
	}
}

fn test_instruction_budget_prunes_excluded_dirs() {
	assert dir_is_excluded('node_modules', ['node_modules/**'])
	assert dir_is_excluded('node_modules', ['node_modules/**/*'])
	assert dir_is_excluded('packages/app/node_modules', ['**/node_modules/**'])
	assert !dir_is_excluded('.rules', ['.rules/*'])
	assert !dir_is_excluded('src', ['node_modules/**'])

	tmp := os.join_path(os.temp_dir(), 'fd_inst_prune_${time.now().unix_nano()}')
	os.mkdir_all(os.join_path(tmp, 'node_modules', 'pkg')) or { panic(err) }
	defer {
		os.chmod(os.join_path(tmp, 'node_modules'), 0o755) or {}
		os.rmdir_all(tmp) or {}
	}
	os.write_file(os.join_path(tmp, 'AGENTS.md'), 'rules') or { panic(err) }
	os.write_file(os.join_path(tmp, 'node_modules', 'pkg', 'AGENTS.md'), 'should be pruned') or {
		panic(err)
	}
	// Make node_modules unreadable on POSIX: if pruning works, we never enter it and get ok (not partial_scan).
	$if !windows {
		os.chmod(os.join_path(tmp, 'node_modules'), 0o000) or {}
	}
	res := run_check(CheckConfig{
		name:      'Pruned scan'
		kind:      'instruction_budget'
		target:    tmp
		include:   ['AGENTS.md', '**/AGENTS.md']
		exclude:   ['node_modules/**']
		max_bytes: 100
	})
	assert res.status == 'pass'
	assert res.code == 'ok'
}
