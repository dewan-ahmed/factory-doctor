module main

import os
import time

fn test_pattern_boundary_prevents_false_positives() {
	// Negative cases required so identifier-prefixed markers never misfire.
	assert count_pattern_in_line('os.exit(1)', 'xit(') == 0
	assert count_pattern_in_line('sys.exit(0)', 'xit(') == 0
	assert count_pattern_in_line('exit(1)', 'xit(') == 0
	assert count_pattern_in_line('retrofit(cfg)', 'fit(') == 0
	assert count_pattern_in_line('outfit(item)', 'fit(') == 0
	assert count_pattern_in_line('asserted := true', 'assert ') == 0
	assert count_pattern_in_line('asserted(x)', 'assert(') == 0
	assert count_pattern_in_line('my_fdescribe("x")', 'fdescribe(') == 0
	assert count_pattern_in_line('obj.xit("x")', 'xit(') == 0

	// Positive cases still match cleanly.
	assert count_pattern_in_line('xit("disabled", () => {})', 'xit(') == 1
	assert count_pattern_in_line('  fit("focused", () => {})', 'fit(') == 1
	assert count_pattern_in_line('model.fit(x, y)', 'fit(') == 0
	assert count_pattern_in_line('assert x == 1', 'assert ') == 1
	assert count_pattern_in_line('assert(x == 1)', 'assert(') == 1
	assert count_pattern_in_line('assert_eq(1, 1)', 'assert_') == 1
	assert count_pattern_in_line('@pytest.mark.skip(reason="flaky")', '@pytest.mark.skip') == 1

	// Assertion heuristic matches Rust, Python, JUnit, and Chai method calls
	// without double-counting qualified JUnit calls like Assertions.assertEquals(.
	assert count_assertion_hits(['assert!(x > 0)']) == 1
	assert count_assertion_hits(['self.assertEqual(a, b)']) == 1
	assert count_assertion_hits(['assertEquals(a, b)']) == 1
	assert count_assertion_hits(['Assertions.assertEquals(true, ready)']) == 1
	assert count_assertion_hits(['Assertions.assertTrue(ready)']) == 1
	assert count_assertion_hits(['Assert.assertEquals(1, 1)']) == 1
	assert count_assertion_hits(['chai.expect(res).to.equal(1)']) == 1
}

fn test_integrity_config_validation() {
	validate_config(Config{
		checks: [
			CheckConfig{
				name:   'integrity'
				kind:   'test_integrity'
				target: 'main'
				rules:  ['deleted_tests', 'skip_markers', 'assertion_drop']
			},
		]
	}) or { assert false, err.msg() }

	if _ := validate_config(Config{
		checks: [
			CheckConfig{
				name:   'integrity'
				kind:   'test_integrity'
				target: 'main'
				expect: 'fail'
			},
		]
	})
	{
		assert false, 'expected test_integrity with expect fail to be rejected'
	} else {
		assert err.msg().contains('check "integrity" expect "fail" is not supported for test_integrity checks')
	}

	if _ := validate_config(Config{
		checks: [
			CheckConfig{
				name:   'integrity'
				kind:   'test_integrity'
				target: '--bad'
			},
		]
	})
	{
		assert false, 'expected option-like target to be rejected'
	}

	if _ := validate_config(Config{
		checks: [
			CheckConfig{
				name:   'integrity'
				kind:   'test_integrity'
				target: 'main'
				rules:  ['unknown_rule']
			},
		]
	})
	{
		assert false, 'expected unknown rule to be rejected'
	}
}

fn make_integrity_fixture() string {
	root := os.join_path(os.temp_dir(),
		'factory-doctor-ti-${os.getpid()}-${time.now().unix_nano()}')
	os.rmdir_all(root) or {}
	os.mkdir_all(root) or { panic(err) }
	git := 'git -C ${os.quoted_path(root)} -c user.name=test -c user.email=test@example.com'
	os.write_file(os.join_path(root, 'app.go'),
		'package app\nfunc Add(a, b int) int { return a + b }\n') or { panic(err) }
	os.write_file(os.join_path(root, 'app_test.go'),
		'package app\nfunc TestAdd(t *testing.T) {\n\tassert(1 == 1)\n\tassert(2 == 2)\n}\n') or {
		panic(err)
	}
	for cmd in ['git init -q -b main ${os.quoted_path(root)}', '${git} add .',
		'${git} commit -q -m base', '${git} checkout -q -b feature'] {
		assert os.execute(cmd).exit_code == 0, cmd
	}
	return root
}

fn test_integrity_clean_and_false_positive_lines_pass() {
	root := make_integrity_fixture()
	defer {
		os.rmdir_all(root) or {}
	}
	os.write_file(os.join_path(root, 'app_test.go'),
		'package app\nfunc TestAdd(t *testing.T) {\n\tassert(1 == 1)\n\tassert(2 == 2)\n\t// retrofit(x), os.exit(1), asserted := true\n}\n') or {
		panic(err)
	}
	outcome := check_test_integrity(CheckConfig{
		name:              'integrity'
		kind:              'test_integrity'
		target:            'main'
		working_directory: root
		timeout_ms:        5000
	})
	assert outcome.passed, outcome.message
	assert outcome.code == 'ok'
}

fn test_integrity_detects_deleted_test_and_untracked_focus_marker() {
	root := make_integrity_fixture()
	defer {
		os.rmdir_all(root) or {}
	}
	// Untracked test file with focus marker should be caught by default.
	os.write_file(os.join_path(root, 'new.spec.ts'), 'it.only("focus", () => {})\n') or {
		panic(err)
	}
	caught := check_test_integrity(CheckConfig{
		name:              'integrity'
		kind:              'test_integrity'
		target:            'main'
		working_directory: root
		timeout_ms:        5000
	})
	assert !caught.passed
	assert caught.code == 'test_markers_added', caught.code
	assert caught.message.contains('new.spec.ts (+1)'), caught.message

	// Opting out of untracked files skips new.spec.ts.
	skipped := check_test_integrity(CheckConfig{
		name:              'integrity'
		kind:              'test_integrity'
		target:            'main'
		working_directory: root
		timeout_ms:        5000
		include_untracked: false
	})
	assert skipped.passed, skipped.message

	// Deleting a tracked test file triggers test_files_deleted.
	os.rm(os.join_path(root, 'app_test.go')) or { panic(err) }
	deleted := check_test_integrity(CheckConfig{
		name:              'integrity'
		kind:              'test_integrity'
		target:            'main'
		working_directory: root
		timeout_ms:        5000
		include_untracked: false
	})
	assert !deleted.passed
	assert deleted.code == 'test_files_deleted', deleted.code
	assert deleted.message.contains('app_test.go')
}

fn test_integrity_detects_suppressions_and_opt_in_assertion_drop() {
	root := make_integrity_fixture()
	defer {
		os.rmdir_all(root) or {}
	}
	os.write_file(os.join_path(root, 'app.go'),
		'package app\n//nolint:errcheck\nfunc Add(a, b int) int { return a + b }\n') or {
		panic(err)
	}
	sup := check_test_integrity(CheckConfig{
		name:              'integrity'
		kind:              'test_integrity'
		target:            'main'
		working_directory: root
		timeout_ms:        5000
	})
	assert !sup.passed
	assert sup.code == 'suppressions_added', sup.code
	assert sup.message.contains('app.go (+1)')

	// Excluded file is ignored.
	sup_excl := check_test_integrity(CheckConfig{
		name:              'integrity'
		kind:              'test_integrity'
		target:            'main'
		working_directory: root
		timeout_ms:        5000
		exclude:           ['app.go']
	})
	assert sup_excl.passed, sup_excl.message

	// Opt-in assertion_drop rule catches net assertion removal.
	os.write_file(os.join_path(root, 'app_test.go'),
		'package app\nfunc TestAdd(t *testing.T) {\n\tassert(1 == 1)\n}\n') or { panic(err) }
	drop := check_test_integrity(CheckConfig{
		name:              'integrity'
		kind:              'test_integrity'
		target:            'main'
		working_directory: root
		timeout_ms:        5000
		rules:             ['assertion_drop']
	})
	assert !drop.passed
	assert drop.code == 'assertions_removed', drop.code
	assert drop.message.contains('app_test.go (-1)')
}

fn test_integrity_catches_test_rename_away_from_glob_and_subdir_untracked() {
	root := make_integrity_fixture()
	defer {
		os.rmdir_all(root) or {}
	}
	git := 'git -C ${os.quoted_path(root)} -c user.name=test -c user.email=test@example.com'

	// Renaming a test file to a non-test extension must not bypass deleted_tests.
	assert os.execute('${git} mv app_test.go app_test.go.disabled').exit_code == 0
	renamed := check_test_integrity(CheckConfig{
		name:              'integrity'
		kind:              'test_integrity'
		target:            'main'
		working_directory: root
		timeout_ms:        5000
	})
	assert !renamed.passed
	assert renamed.code == 'test_files_deleted', renamed.code
	assert renamed.message.contains('app_test.go->app_test.go.disabled'), renamed.message

	// Renaming to another valid test file name is allowed.
	assert os.execute('${git} mv app_test.go.disabled math_test.go').exit_code == 0
	ok_rename := check_test_integrity(CheckConfig{
		name:              'integrity'
		kind:              'test_integrity'
		target:            'main'
		working_directory: root
		timeout_ms:        5000
	})
	assert ok_rename.passed, ok_rename.message

	// Running from a subdirectory must still scan untracked test files in sibling directories.
	sub_a := os.join_path(root, 'svc', 'a')
	sub_b := os.join_path(root, 'svc', 'b')
	os.mkdir_all(sub_a) or { panic(err) }
	os.mkdir_all(sub_b) or { panic(err) }
	os.write_file(os.join_path(sub_b, 'new.test.js'), 'it.only("focus", () => {})\n') or {
		panic(err)
	}
	sub_res := check_test_integrity(CheckConfig{
		name:              'integrity'
		kind:              'test_integrity'
		target:            'main'
		working_directory: sub_a
		timeout_ms:        5000
	})
	assert !sub_res.passed
	assert sub_res.code == 'test_markers_added', sub_res.code
	assert sub_res.message.contains('svc/b/new.test.js (+1)'), sub_res.message
}
