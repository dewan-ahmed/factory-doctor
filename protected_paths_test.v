module main

import os
import time

fn test_protected_paths_config_validation() {
	validate_config(Config{
		checks: [
			CheckConfig{
				name:    'protect-ci'
				kind:    'protected_paths'
				target:  'main'
				include: ['.github/workflows/**', 'CODEOWNERS']
			},
		]
	}) or { assert false, err.msg() }

	if _ := validate_config(Config{
		checks: [
			CheckConfig{
				name:   'protect-ci'
				kind:   'protected_paths'
				target: 'main'
			},
		]
	})
	{
		assert false, 'expected empty include to fail validation'
	}

	if _ := validate_config(Config{
		checks: [
			CheckConfig{
				name:    'protect-ci'
				kind:    'protected_paths'
				target:  '-bad'
				include: ['CODEOWNERS']
			},
		]
	})
	{
		assert false, 'expected option-like target to fail validation'
	}

	if _ := validate_config(Config{
		checks: [
			CheckConfig{
				name:    'protect-ci'
				kind:    'protected_paths'
				target:  'main'
				include: ['CODEOWNERS']
				expect:  'fail'
			},
		]
	})
	{
		assert false, 'expected expect fail to fail validation'
	} else {
		assert err.msg().contains('check "protect-ci" expect "fail" is not supported for protected_paths checks')
	}
}

fn make_protected_fixture() string {
	root := os.join_path(os.temp_dir(),
		'factory-doctor-pp-${os.getpid()}-${time.now().unix_nano()}')
	os.rmdir_all(root) or {}
	os.mkdir_all(os.join_path(root, '.github', 'workflows')) or { panic(err) }
	git := 'git -C ${os.quoted_path(root)} -c user.name=test -c user.email=test@example.com'
	os.write_file(os.join_path(root, '.github', 'workflows', 'ci.yml'), 'name: CI\n') or {
		panic(err)
	}
	os.write_file(os.join_path(root, 'CODEOWNERS'), '* @owner\n') or { panic(err) }
	os.write_file(os.join_path(root, 'app.txt'), 'hello\n') or { panic(err) }
	for cmd in ['git init -q -b main ${os.quoted_path(root)}', '${git} add .',
		'${git} commit -q -m base', '${git} checkout -q -b feature'] {
		assert os.execute(cmd).exit_code == 0, cmd
	}
	return root
}

fn test_protected_paths_modified_renamed_excluded_and_untracked() {
	root := make_protected_fixture()
	defer {
		os.rmdir_all(root) or {}
	}
	git := 'git -C ${os.quoted_path(root)} -c user.name=test -c user.email=test@example.com'

	// Non-protected edit passes.
	os.write_file(os.join_path(root, 'app.txt'), 'updated\n') or { panic(err) }
	clean := check_protected_paths(CheckConfig{
		name:              'protect'
		kind:              'protected_paths'
		target:            'main'
		working_directory: root
		timeout_ms:        5000
		include:           ['.github/workflows/**', 'CODEOWNERS']
	})
	assert clean.passed, clean.message

	// Untracked protected workflow is caught by default.
	os.write_file(os.join_path(root, '.github', 'workflows', 'bypass.yml'), 'name: bypass\n') or {
		panic(err)
	}
	untracked_hit := check_protected_paths(CheckConfig{
		name:              'protect'
		kind:              'protected_paths'
		target:            'main'
		working_directory: root
		timeout_ms:        5000
		include:           ['.github/workflows/**', 'CODEOWNERS']
	})
	assert !untracked_hit.passed
	assert untracked_hit.code == 'protected_path_changed'
	assert untracked_hit.message.contains('?:.github/workflows/bypass.yml'), untracked_hit.message

	// Opting out of untracked ignores bypass.yml.
	opt_out := check_protected_paths(CheckConfig{
		name:              'protect'
		kind:              'protected_paths'
		target:            'main'
		working_directory: root
		timeout_ms:        5000
		include:           ['.github/workflows/**', 'CODEOWNERS']
		include_untracked: false
	})
	assert opt_out.passed, opt_out.message

	// Exclude skips bypass.yml.
	excluded := check_protected_paths(CheckConfig{
		name:              'protect'
		kind:              'protected_paths'
		target:            'main'
		working_directory: root
		timeout_ms:        5000
		include:           ['.github/workflows/**', 'CODEOWNERS']
		exclude:           ['.github/workflows/bypass.yml']
	})
	assert excluded.passed, excluded.message

	// Running from a subdirectory still catches untracked protected files elsewhere in the repo.
	subdir := os.join_path(root, 'pkg')
	os.mkdir_all(subdir) or { panic(err) }
	sub_hit := check_protected_paths(CheckConfig{
		name:              'protect'
		kind:              'protected_paths'
		target:            'main'
		working_directory: subdir
		timeout_ms:        5000
		include:           ['.github/workflows/**']
	})
	assert !sub_hit.passed
	assert sub_hit.code == 'protected_path_changed'
	assert sub_hit.message.contains('?:.github/workflows/bypass.yml'), sub_hit.message

	// Renaming a protected file out of its path is still caught via old_path,
	// even if the destination matches exclude.
	assert os.execute('${git} mv CODEOWNERS OWNERS_MOVED').exit_code == 0
	renamed := check_protected_paths(CheckConfig{
		name:              'protect'
		kind:              'protected_paths'
		target:            'main'
		working_directory: root
		timeout_ms:        5000
		include:           ['CODEOWNERS']
		exclude:           ['OWNERS_MOVED']
		include_untracked: false
	})
	assert !renamed.passed
	assert renamed.code == 'protected_path_changed'
	assert renamed.message.contains('R:CODEOWNERS->OWNERS_MOVED'), renamed.message
}
