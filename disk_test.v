module main

import os
import time

fn test_disk_check_passes_and_fails_on_thresholds() {
	tmp := os.join_path(os.temp_dir(), 'fd_disk_${time.now().unix_nano()}')
	os.mkdir_all(tmp) or { panic(err) }
	defer {
		os.rmdir_all(tmp) or {}
	}

	ok_res := run_check(CheckConfig{
		name:        'Free space ok'
		kind:        'disk'
		target:      tmp
		min_free_mb: 1
	})
	assert ok_res.status == 'pass'
	assert ok_res.code == 'ok'
	assert ok_res.phase == 'preflight'

	fail_res := run_check(CheckConfig{
		name:        'Impossible free space'
		kind:        'disk'
		target:      tmp
		min_free_mb: 999_999_999
	})
	assert fail_res.status == 'fail'
	assert fail_res.code == 'low_disk_space'

	missing_res := run_check(CheckConfig{
		name:        'Missing mount'
		kind:        'disk'
		target:      os.join_path(tmp, 'does_not_exist')
		min_free_mb: 1
	})
	assert missing_res.status == 'fail'
	assert missing_res.code == 'path_not_found'
}

fn test_directory_budget_checks_size_entries_stale_and_symlinks() {
	tmp := os.join_path(os.temp_dir(), 'fd_dirbudget_${time.now().unix_nano()}')
	os.mkdir_all(os.join_path(tmp, 'sub_a')) or { panic(err) }
	os.mkdir_all(os.join_path(tmp, 'sub_b')) or { panic(err) }
	defer {
		os.rmdir_all(tmp) or {}
	}

	// Write ~1.1 MiB inside sub_a.
	big := 'a'.repeat(1_150_000)
	os.write_file(os.join_path(tmp, 'sub_a', 'blob.bin'), big) or { panic(err) }

	// Add a self-referencing symlink on POSIX to ensure traversal skips symlinks cleanly.
	$if !windows {
		os.symlink(tmp, os.join_path(tmp, 'sub_b', 'loop_link')) or {}
	}

	pass_res := run_check(CheckConfig{
		name:        'Dir budget ok'
		kind:        'directory_budget'
		target:      tmp
		max_mb:      5
		max_entries: 5
	})
	assert pass_res.status == 'pass'
	assert pass_res.code == 'ok'

	size_fail := run_check(CheckConfig{
		name:   'Dir too large'
		kind:   'directory_budget'
		target: tmp
		max_mb: 1
	})
	assert size_fail.status == 'fail'
	assert size_fail.code == 'dir_too_large'

	entries_fail := run_check(CheckConfig{
		name:        'Too many entries'
		kind:        'directory_budget'
		target:      tmp
		max_entries: 1
	})
	assert entries_fail.status == 'fail'
	assert entries_fail.code == 'too_many_entries'

	// Backdate sub_a and sub_b by 48 hours on POSIX (Windows _utime rejects directories).
	$if !windows {
		old_time := time.now().unix() - 48 * 3600
		os.utime(os.join_path(tmp, 'sub_a'), int(old_time), int(old_time)) or { panic(err) }
		os.utime(os.join_path(tmp, 'sub_b'), int(old_time), int(old_time)) or { panic(err) }

		stale_fail := run_check(CheckConfig{
			name:              'Stale subdirs'
			kind:              'directory_budget'
			target:            tmp
			max_stale_dirs:    1
			stale_after_hours: 24
		})
		assert stale_fail.status == 'fail'
		assert stale_fail.code == 'stale_dirs_found'

		stale_pass := run_check(CheckConfig{
			name:              'Stale subdirs within cap'
			kind:              'directory_budget'
			target:            tmp
			max_stale_dirs:    2
			stale_after_hours: 24
		})
		assert stale_pass.status == 'pass'
	}
}

fn test_disk_and_directory_budget_config_validation() {
	// Missing threshold on disk.
	if _ := validate_config(Config{
		checks: [
			CheckConfig{
				name:   'bad disk'
				kind:   'disk'
				target: '.'
			},
		]
	})
	{
		assert false, 'expected disk threshold error'
	}

	// Out-of-range percentage on disk.
	if _ := validate_config(Config{
		checks: [
			CheckConfig{
				name:         'bad pct'
				kind:         'disk'
				target:       '.'
				min_free_pct: 100
			},
		]
	})
	{
		assert false, 'expected disk percentage error'
	}

	// Paired stale fields on directory_budget.
	if _ := validate_config(Config{
		checks: [
			CheckConfig{
				name:           'unpaired stale'
				kind:           'directory_budget'
				target:         '.'
				max_stale_dirs: 2
			},
		]
	})
	{
		assert false, 'expected stale_after_hours pairing error'
	}

	// Disallow expect: fail on disk.
	if _ := validate_config(Config{
		checks: [
			CheckConfig{
				name:        'denial disk'
				kind:        'disk'
				target:      '.'
				min_free_mb: 1
				expect:      'fail'
			},
		]
	})
	{
		assert false, 'expected expect:fail rejection on disk'
	}
}
