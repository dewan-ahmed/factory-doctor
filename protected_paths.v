module main

// check_protected_paths fails when any tracked change (including both old and
// new paths of renames/copies) or untracked non-ignored file matches check.include
// without matching check.exclude.
fn check_protected_paths(check CheckConfig) Outcome {
	changes := git_name_status(check, check.target) or {
		return Outcome{
			code:    err.msg().all_before(':')
			message: err.msg().all_after(': ')
		}
	}
	mut hits := []string{}
	for change in changes {
		if change.paths.len == 0 {
			continue
		}
		mut matched := false
		for path in change.paths {
			if check.exclude.any(diff_excluded(it, [path])) {
				continue
			}
			if matches_any_glob(check.include, [path]) {
				matched = true
				break
			}
		}
		if matched {
			status_str := [change.status].bytestr()
			if change.paths.len >= 2 {
				hits << '${status_str}:${printable(change.paths[0])}->${printable(change.paths[1])}'
			} else {
				hits << '${status_str}:${printable(change.paths[0])}'
			}
		}
	}
	if check.include_untracked {
		repo_root := git_repo_root(check) or { check.working_directory }
		untracked_check := CheckConfig{
			...check
			working_directory: repo_root
		}
		untracked := git_untracked(untracked_check) or {
			return Outcome{
				code:    err.msg().all_before(':')
				message: err.msg().all_after(': ')
			}
		}
		for rel in untracked {
			if check.exclude.any(diff_excluded(it, [rel])) {
				continue
			}
			if matches_any_glob(check.include, [rel]) {
				hits << '?:${printable(rel)}'
			}
		}
	}
	hits.sort()
	if hits.len == 0 {
		return Outcome{
			passed:  true
			code:    'ok'
			message: 'no protected paths changed against ${check.target}'
		}
	}
	return Outcome{
		passed:  false
		code:    'protected_path_changed'
		message: 'protected paths changed (${hits.len}): ${hits.join(', ')}'
	}
}
