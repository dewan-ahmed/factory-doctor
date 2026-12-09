module main

import os
import time

struct MatchedInstruction {
	rel  string
	size i64
}

fn check_instruction_budget(check CheckConfig) Outcome {
	if !os.exists(check.target) || !os.is_dir(check.target) {
		return Outcome{
			code:    'path_not_found'
			message: 'directory does not exist'
		}
	}
	root := os.norm_path(check.target)
	deadline := time.now().add(i64(check.timeout_ms) * time.millisecond)
	mut stack := ['']
	mut matched := []MatchedInstruction{}

	for stack.len > 0 {
		if time.now() > deadline {
			return Outcome{
				code:    'directory_scan_timeout'
				message: 'instruction scan exceeded ${check.timeout_ms} ms'
			}
		}
		rel_dir := stack.pop()
		abs_dir := if rel_dir == '' { root } else { os.join_path(root, rel_dir) }
		entries := os.ls(abs_dir) or {
			return Outcome{
				code:    'stat_failed'
				message: 'could not read subdirectory ${abs_dir}: ${err.msg()}'
			}
		}
		for entry in entries {
			if time.now() > deadline {
				return Outcome{
					code:    'directory_scan_timeout'
					message: 'instruction scan exceeded ${check.timeout_ms} ms'
				}
			}
			if entry == '.git' {
				continue
			}
			rel := if rel_dir == '' { entry } else { '${rel_dir}/${entry}' }
			abs := os.join_path(abs_dir, entry)
			if os.is_link(abs) {
				continue
			}
			if os.is_dir(abs) {
				stack << rel
				continue
			}
			if check.exclude.any(diff_excluded(it, [rel])) {
				continue
			}
			if matches_any_glob(check.include, [rel]) {
				matched << MatchedInstruction{
					rel:  rel
					size: os.file_size(abs)
				}
			}
		}
	}

	matched.sort(a.rel < b.rel)
	if matched.len == 0 {
		if check.require_non_empty {
			return Outcome{
				code:    'no_instructions_found'
				message: 'no files matched include patterns'
			}
		}
		return Outcome{
			passed:  true
			code:    'ok'
			message: '0 files, 0 bytes (~0 tokens)'
		}
	}

	mut total_bytes := i64(0)
	mut largest := matched[0]
	mut empty_files := []string{}
	mut oversized_files := []string{}

	for item in matched {
		total_bytes += item.size
		if item.size > largest.size {
			largest = item
		}
		if check.require_non_empty && item.size == 0 {
			empty_files << item.rel
		}
		if check.max_file_bytes > 0 && item.size > i64(check.max_file_bytes) {
			oversized_files << '${item.rel} (${item.size} B)'
		}
	}

	est_tokens := total_bytes / 4
	if empty_files.len > 0 {
		return Outcome{
			code:    'empty_instruction_file'
			message: 'empty instruction file(s): ${empty_files.join(', ')}'
		}
	}
	if oversized_files.len > 0 {
		return Outcome{
			code:    'file_too_large'
			message: '${oversized_files.join(', ')} exceeds max_file_bytes ${check.max_file_bytes}'
		}
	}
	if check.max_bytes > 0 && total_bytes > i64(check.max_bytes) {
		return Outcome{
			code:    'budget_exceeded'
			message: '${total_bytes} bytes (~${est_tokens} tokens) across ${matched.len} file(s) exceeds max_bytes ${check.max_bytes}; largest: ${largest.rel} (${largest.size} B)'
		}
	}
	if check.warn_bytes > 0 && total_bytes > i64(check.warn_bytes) {
		return Outcome{
			warned:  true
			code:    'budget_warning'
			message: '${total_bytes} bytes (~${est_tokens} tokens) across ${matched.len} file(s) exceeds warn_bytes ${check.warn_bytes}; largest: ${largest.rel} (${largest.size} B)'
		}
	}
	return Outcome{
		passed:  true
		code:    'ok'
		message: '${matched.len} file(s), ${total_bytes} bytes (~${est_tokens} tokens)'
	}
}
