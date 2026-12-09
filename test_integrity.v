module main

const default_test_integrity_rules = ['deleted_tests', 'skip_markers', 'focus_markers',
	'suppressions']

const default_test_globs = [
	'*_test.go',
	'*_test.v',
	'test_*.py',
	'*_test.py',
	'*.test.js',
	'*.test.ts',
	'*.test.jsx',
	'*.test.tsx',
	'*.spec.js',
	'*.spec.ts',
	'*.spec.jsx',
	'*.spec.tsx',
	'*Test.java',
	'*Tests.java',
	'*IT.java',
	'*Test.cs',
	'*Tests.cs',
	'*_spec.rb',
	'*_test.rb',
]

const skip_marker_patterns = [
	't.Skip(',
	't.Skipf(',
	't.SkipNow(',
	'it.skip(',
	'test.skip(',
	'describe.skip(',
	'xit(',
	'xdescribe(',
	'xtest(',
	'@pytest.mark.skip',
	'@unittest.skip',
	'@Disabled',
	'@Ignore',
	'pytest.skip(',
	'#[ignore',
]

const focus_marker_patterns = [
	'it.only(',
	'test.only(',
	'describe.only(',
	'fit(',
	'fdescribe(',
	'ftest(',
]

const suppression_patterns = [
	'//nolint',
	'// nolint',
	'# noqa',
	'# type: ignore',
	'eslint-disable',
	'@ts-ignore',
	'@ts-expect-error',
	'#[allow(',
	'@SuppressWarnings',
]

const assertion_patterns = [
	'assert ',
	'assert(',
	'assert!(',
	'assert_',
	'assertEqual(',
	'assertEquals(',
	'expect(',
	'require.',
	'assert.',
	'Assert.',
	'Assertions.',
]

const assertion_dot_allowed_patterns = [
	'assertEqual(',
	'assertEquals(',
	'expect(',
]

// check_test_integrity detects deleted tests, added skip/focus markers, added
// linter/type suppressions, and (opt-in) net assertion drops against a base ref.
// Untracked non-ignored files are included by default unless include_untracked is false.
fn check_test_integrity(check CheckConfig) Outcome {
	rules := if check.rules.len > 0 { check.rules } else { default_test_integrity_rules }
	test_globs := if check.include.len > 0 { check.include } else { default_test_globs }

	mut deleted_tests := []string{}
	if 'deleted_tests' in rules {
		changes := git_name_status(check, check.target) or {
			return Outcome{
				code:    err.msg().all_before(':')
				message: err.msg().all_after(': ')
			}
		}
		for change in changes {
			if change.paths.len == 0 {
				continue
			}
			if change.status == `D` {
				if check.exclude.any(diff_excluded(it, change.paths)) {
					continue
				}
				if matches_any_glob(test_globs, change.paths) {
					deleted_tests << printable(change.paths[0])
				}
			} else if change.status == `R` && change.paths.len >= 2 {
				old_path := change.paths[0]
				new_path := change.paths[1]
				if check.exclude.any(diff_excluded(it, [old_path])) {
					continue
				}
				if !matches_any_glob(test_globs, [old_path]) {
					continue
				}
				new_is_excluded := check.exclude.any(diff_excluded(it, [new_path]))
				if new_is_excluded || !matches_any_glob(test_globs, [new_path]) {
					deleted_tests << '${printable(old_path)}->${printable(new_path)}'
				}
			}
		}
		deleted_tests.sort()
	}

	need_patch := 'skip_markers' in rules || 'focus_markers' in rules || 'suppressions' in rules
		|| 'assertion_drop' in rules
	mut patches := []PatchFile{}
	if need_patch {
		patches = git_patch(check, check.target) or {
			return Outcome{
				code:    err.msg().all_before(':')
				message: err.msg().all_after(': ')
			}
		}
		if check.include_untracked {
			untracked := git_untracked(check) or {
				return Outcome{
					code:    err.msg().all_before(':')
					message: err.msg().all_after(': ')
				}
			}
			repo_root := git_repo_root(check) or { check.working_directory }
			for rel in untracked {
				if check.exclude.any(diff_excluded(it, [rel])) {
					continue
				}
				up := read_untracked_as_patch(repo_root, rel) or { continue }
				if !up.binary {
					patches << up
				}
			}
		}
	}

	mut marker_findings := []string{}
	mut suppression_findings := []string{}
	mut assertion_findings := []string{}

	mut marker_patterns := []string{}
	if 'skip_markers' in rules {
		marker_patterns << skip_marker_patterns
	}
	if 'focus_markers' in rules {
		marker_patterns << focus_marker_patterns
	}

	for pf in patches {
		if pf.binary || pf.path == '' {
			continue
		}
		mut candidate_paths := [pf.path]
		if pf.old_path != '' && pf.old_path != pf.path {
			candidate_paths << pf.old_path
		}
		if check.exclude.any(diff_excluded(it, candidate_paths)) {
			continue
		}
		is_test := matches_any_glob(test_globs, candidate_paths)

		if is_test && marker_patterns.len > 0 {
			net := count_pattern_hits(pf.added, marker_patterns) - count_pattern_hits(pf.removed,
				marker_patterns)
			if net > 0 {
				marker_findings << '${printable(pf.path)} (+${net})'
			}
		}
		if 'suppressions' in rules {
			net := count_pattern_hits(pf.added, suppression_patterns) - count_pattern_hits(pf.removed,
				suppression_patterns)
			if net > 0 {
				suppression_findings << '${printable(pf.path)} (+${net})'
			}
		}
		if is_test && 'assertion_drop' in rules {
			net_drop := count_assertion_hits(pf.removed) - count_assertion_hits(pf.added)
			if net_drop > 0 {
				assertion_findings << '${printable(pf.path)} (-${net_drop})'
			}
		}
	}

	marker_findings.sort()
	suppression_findings.sort()
	assertion_findings.sort()

	mut parts := []string{}
	mut code := ''
	if deleted_tests.len > 0 {
		code = 'test_files_deleted'
		parts << 'deleted tests: ${deleted_tests.join(', ')}'
	}
	if marker_findings.len > 0 {
		if code == '' {
			code = 'test_markers_added'
		}
		parts << 'test markers added: ${marker_findings.join(', ')}'
	}
	if suppression_findings.len > 0 {
		if code == '' {
			code = 'suppressions_added'
		}
		parts << 'suppressions added: ${suppression_findings.join(', ')}'
	}
	if assertion_findings.len > 0 {
		if code == '' {
			code = 'assertions_removed'
		}
		parts << 'assertions removed: ${assertion_findings.join(', ')}'
	}

	if code == '' {
		return Outcome{
			passed:  true
			code:    'ok'
			message: 'test integrity clean against ${check.target}'
		}
	}
	return Outcome{
		passed:  false
		code:    code
		message: parts.join('; ')
	}
}

fn matches_any_glob(patterns []string, paths []string) bool {
	return patterns.any(diff_excluded(it, paths))
}

fn count_pattern_hits(lines []string, patterns []string) int {
	mut total := 0
	for line in lines {
		for pattern in patterns {
			total += count_pattern_in_line(line, pattern)
		}
	}
	return total
}

fn count_assertion_hits(lines []string) int {
	mut total := 0
	for line in lines {
		for pattern in assertion_patterns {
			allow_dot := pattern in assertion_dot_allowed_patterns
			total += count_pattern_in_line_mode(line, pattern, allow_dot)
		}
	}
	return total
}

// count_pattern_in_line counts non-overlapping occurrences of pattern in line.
// Patterns starting with an identifier character match only when the preceding
// byte is not in [A-Za-z0-9_$.], preventing false positives like `exit(` matching
// `xit(` or `retrofit(` matching `fit(`.
fn count_pattern_in_line(line string, pattern string) int {
	return count_pattern_in_line_mode(line, pattern, false)
}

fn count_pattern_in_line_mode(line string, pattern string, allow_dot bool) int {
	if pattern.len == 0 || line.len < pattern.len {
		return 0
	}
	needs_boundary := is_ident_start(pattern[0])
	mut count := 0
	mut pos := 0
	for pos <= line.len - pattern.len {
		rel := line[pos..].index(pattern) or { break }
		idx := pos + rel
		if !needs_boundary || idx == 0 || !is_ident_boundary_blocker(line[idx - 1], allow_dot) {
			count++
		}
		pos = idx + pattern.len
	}
	return count
}

fn is_ident_start(b u8) bool {
	return (b >= `a` && b <= `z`) || (b >= `A` && b <= `Z`) || (b >= `0` && b <= `9`) || b == `_`
}

fn is_ident_boundary_blocker(b u8, allow_dot bool) bool {
	return is_ident_start(b) || b == `$` || (!allow_dot && b == `.`)
}
