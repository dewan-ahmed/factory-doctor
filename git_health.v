module main

import os
import time

fn check_git_health(check CheckConfig) Outcome {
	if !os.exists(check.target) || !os.is_dir(check.target) {
		return Outcome{
			code:    'not_a_git_repo'
			message: 'target directory does not exist'
		}
	}
	repo_check := CheckConfig{
		...check
		working_directory: check.target
	}
	top_raw := git_capture(repo_check, ['rev-parse', '--show-toplevel']) or {
		return git_health_error(err.msg(), 'not_a_git_repo', 'target is not a git repository')
	}
	repo_root := top_raw.trim_space()
	git_dir_raw := git_capture(repo_check, ['rev-parse', '--absolute-git-dir']) or {
		return git_health_error(err.msg(), 'not_a_git_repo', 'could not resolve git directory')
	}
	git_dir := git_dir_raw.trim_space()
	common_dir_raw := git_capture(repo_check, ['rev-parse', '--path-format=absolute',
		'--git-common-dir']) or {
		git_capture(repo_check, ['rev-parse', '--git-common-dir']) or { git_dir }
	}
	mut common_dir := common_dir_raw.trim_space().split('\n').last().trim_space()
	if common_dir == '' || common_dir.starts_with('--') {
		common_dir =
			(git_capture(repo_check, ['rev-parse', '--git-common-dir']) or { git_dir }).trim_space()
	}
	if common_dir != '' && !os.is_abs_path(common_dir) {
		common_dir = os.norm_path(os.join_path(check.target, common_dir))
	}

	if check.check_locks {
		locks := find_git_locks(git_dir, common_dir, check.stale_lock_seconds)
		if locks.len > 0 {
			return Outcome{
				code:    'git_lock_present'
				message: 'stale git lock file(s): ${locks.join(', ')}'
			}
		}
	}

	if check.check_fsck {
		git_capture(repo_check, ['fsck', '--connectivity-only', '--no-dangling']) or {
			return git_health_error(err.msg(), 'git_corrupt', 'git fsck failed: ${err.msg()}')
		}
	}

	if check.max_path_length > 0 {
		root_check := CheckConfig{
			...check
			working_directory: repo_root
		}
		ls_out := git_capture(root_check, ['-c', 'core.quotePath=false', 'ls-files']) or {
			return git_health_error(err.msg(), 'git_corrupt', 'git ls-files failed: ${err.msg()}')
		}
		mut longest_path := ''
		mut longest_len := 0
		for raw_line in ls_out.split('\n') {
			rel := raw_line.trim_right('\r')
			if rel == '' {
				continue
			}
			full_len := path_len_for_os('${repo_root}/${rel}')
			if full_len > check.max_path_length && full_len > longest_len {
				longest_len = full_len
				longest_path = rel
			}
		}
		if longest_len > 0 {
			return Outcome{
				code:    'path_too_long'
				message: '${longest_path} full path length ${longest_len} exceeds max_path_length ${check.max_path_length}'
			}
		}
	}

	if check.require_longpaths {
		$if windows {
			lp := check_git_longpaths(repo_check)
			if !lp.passed {
				return lp
			}
		}
	}

	return Outcome{
		passed:  true
		code:    'ok'
		message: 'git repository is healthy'
	}
}

fn git_health_error(err_msg string, default_code string, default_msg string) Outcome {
	if err_msg.starts_with('command_timeout:') {
		return Outcome{
			code:    'command_timeout'
			message: err_msg.all_after('command_timeout:').trim_space()
		}
	}
	if err_msg.starts_with('executable_not_found:') {
		return Outcome{
			code:    'executable_not_found'
			message: err_msg.all_after('executable_not_found:').trim_space()
		}
	}
	return Outcome{
		code:    default_code
		message: default_msg
	}
}

fn check_git_longpaths(repo_check CheckConfig) Outcome {
	val := git_capture(repo_check, ['config', '--get', '--bool', 'core.longpaths']) or { '' }
	if val.trim_space() != 'true' {
		return Outcome{
			code:    'longpaths_disabled'
			message: 'git core.longpaths is not enabled'
		}
	}
	return Outcome{
		passed:  true
		code:    'ok'
		message: 'git core.longpaths is enabled'
	}
}

fn is_lock_stale(path string, stale_lock_seconds int, now_unix i64) bool {
	if stale_lock_seconds <= 0 {
		return true
	}
	mtime := os.file_last_mod_unix(path)
	return now_unix - mtime >= i64(stale_lock_seconds)
}

fn find_git_locks(git_dir string, common_dir string, stale_lock_seconds int) []string {
	now_unix := time.now().unix()
	mut dirs := [git_dir]
	if common_dir != '' && common_dir != git_dir {
		dirs << common_dir
	}
	mut found := []string{}
	top_locks := ['index.lock', 'HEAD.lock', 'packed-refs.lock', 'shallow.lock']
	for base in dirs {
		for name in top_locks {
			p := os.join_path(base, name)
			if os.exists(p) && is_lock_stale(p, stale_lock_seconds, now_unix) && name !in found {
				found << name
			}
		}
		refs_dir := os.join_path(base, 'refs')
		if os.is_dir(refs_dir) {
			mut stack := [refs_dir]
			for stack.len > 0 {
				dir := stack.pop()
				entries := os.ls(dir) or { continue }
				for entry in entries {
					full := os.join_path(dir, entry)
					if os.is_link(full) {
						continue
					}
					if os.is_dir(full) {
						stack << full
					} else if entry.ends_with('.lock')
						&& is_lock_stale(full, stale_lock_seconds, now_unix) {
						rel := full.all_after(base).trim_left('/\\')
						if rel !in found {
							found << rel
						}
					}
				}
			}
		}
	}
	found.sort()
	return found
}

fn path_len_for_os(path string) int {
	$if windows {
		mut units := 0
		for r in path.runes() {
			units += if u32(r) > 0xffff { 2 } else { 1 }
		}
		return units
	} $else {
		return path.len
	}
}
