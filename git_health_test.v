module main

import os
import time

fn init_temp_git_repo(prefix string) string {
	tmp := os.join_path(os.temp_dir(), '${prefix}_${time.now().unix_nano()}')
	os.mkdir_all(tmp) or { panic(err) }
	base := CheckConfig{
		working_directory: tmp
		timeout_ms:        10_000
	}
	git_capture(base, ['init']) or { panic(err) }
	git_capture(base, ['config', 'user.email', 'test@example.com']) or { panic(err) }
	git_capture(base, ['config', 'user.name', 'Test User']) or { panic(err) }
	os.write_file(os.join_path(tmp, 'hello.txt'), 'hello\n') or { panic(err) }
	git_capture(base, ['add', 'hello.txt']) or { panic(err) }
	git_capture(base, ['commit', '-m', 'init']) or { panic(err) }
	return tmp
}

fn test_git_health_healthy_locks_paths_longpaths_and_fsck() {
	tmp := init_temp_git_repo('fd_git_health')
	defer {
		os.rmdir_all(tmp) or {}
	}

	// Clean repo passes with fsck and lock checks.
	ok_res := run_check(CheckConfig{
		name:        'Healthy repo'
		kind:        'git_health'
		target:      tmp
		check_fsck:  true
		check_locks: true
		timeout_ms:  10_000
	})
	assert ok_res.status == 'pass'
	assert ok_res.code == 'ok'
	assert ok_res.phase == 'preflight'

	// Fresh lock file is ignored under default stale_lock_seconds (60),
	// and caught when stale_lock_seconds is 0.
	lock_file := os.join_path(tmp, '.git', 'index.lock')
	os.write_file(lock_file, '') or { panic(err) }
	fresh_lock_res := run_check(CheckConfig{
		name:        'Fresh lock ignored'
		kind:        'git_health'
		target:      tmp
		check_locks: true
		timeout_ms:  10_000
	})
	assert fresh_lock_res.status == 'pass'

	lock_res := run_check(CheckConfig{
		name:               'Stale lock'
		kind:               'git_health'
		target:             tmp
		check_locks:        true
		stale_lock_seconds: 0
		timeout_ms:         10_000
	})
	assert lock_res.status == 'fail'
	assert lock_res.code == 'git_lock_present'
	assert lock_res.message.contains('index.lock')
	os.rm(lock_file) or { panic(err) }

	// Timeout error mapping stays command_timeout rather than git_corrupt.
	to_out := git_health_error('command_timeout: timed out after 3000 ms', 'git_corrupt',
		'git fsck failed')
	assert to_out.code == 'command_timeout'

	// Path length limit check.
	deep_dir := os.join_path(tmp, 'a', 'b', 'c', 'd')
	os.mkdir_all(deep_dir) or { panic(err) }
	os.write_file(os.join_path(deep_dir, 'very_long_filename_here.txt'), 'x\n') or { panic(err) }
	base := CheckConfig{
		working_directory: tmp
		timeout_ms:        10_000
	}
	git_capture(base, ['add', '.']) or { panic(err) }
	path_fail := run_check(CheckConfig{
		name:            'Short path cap'
		kind:            'git_health'
		target:          tmp
		max_path_length: 20
		timeout_ms:      10_000
	})
	assert path_fail.status == 'fail'
	assert path_fail.code == 'path_too_long'

	// core.longpaths helper checks the git setting directly (and run_check only enforces on Windows).
	git_capture(base, ['config', 'core.longpaths', 'false']) or { panic(err) }
	lp_helper_fail := check_git_longpaths(base)
	assert !lp_helper_fail.passed
	assert lp_helper_fail.code == 'longpaths_disabled'

	git_capture(base, ['config', 'core.longpaths', 'true']) or { panic(err) }
	lp_helper_pass := check_git_longpaths(base)
	assert lp_helper_pass.passed
	assert lp_helper_pass.code == 'ok'

	// Non-git directory fails with not_a_git_repo.
	not_repo := os.join_path(os.temp_dir(), 'fd_not_git_${time.now().unix_nano()}')
	os.mkdir_all(not_repo) or { panic(err) }
	defer {
		os.rmdir_all(not_repo) or {}
	}
	non_git := run_check(CheckConfig{
		name:       'Not a repo'
		kind:       'git_health'
		target:     not_repo
		timeout_ms: 10_000
	})
	assert non_git.status == 'fail'
	assert non_git.code == 'not_a_git_repo'
}

fn test_git_health_config_validation() {
	mut ok := true
	validate_config(Config{
		version: 1
		checks:  [
			CheckConfig{
				name:            'Negative path length'
				kind:            'git_health'
				target:          '.'
				max_path_length: -1
			},
		]
	}) or { ok = false }
	assert !ok

	ok = true
	validate_config(Config{
		version: 1
		checks:  [
			CheckConfig{
				name:       'Wrong kind for fsck'
				kind:       'file'
				target:     'README.md'
				check_fsck: true
			},
		]
	}) or { ok = false }
	assert !ok
}
