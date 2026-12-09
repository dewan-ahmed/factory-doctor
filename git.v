module main

import os
import time

const max_untracked_bytes = 1024 * 1024
const binary_sniff_bytes = 8192

struct FileChange {
	status u8
	paths  []string
}

struct PatchFile {
mut:
	path     string
	old_path string
	added    []string
	removed  []string
	binary   bool
}

// git_capture runs git with literal arguments and returns stdout.
// Errors are formatted as "code: message".
fn git_capture(check CheckConfig, args []string) !string {
	path := os.find_abs_path_of_executable('git') or {
		return error('executable_not_found: executable "git" was not found')
	}
	if check.working_directory != '' && !os.is_dir(check.working_directory) {
		return error('working_directory_not_found: working directory does not exist')
	}
	mut process := os.new_process(path)
	process.set_args(args)
	process.use_pgroup = true
	if check.working_directory != '' {
		process.set_work_folder(check.working_directory)
	}
	process.set_redirect_stdio()
	process.run()
	started := time.now()
	mut output := []string{}
	for process.is_alive() {
		if process.is_pending(.stdout) {
			output << process.stdout_read()
		}
		if process.is_pending(.stderr) {
			process.stderr_read()
		}
		if time.since(started).milliseconds() >= check.timeout_ms {
			process.signal_pgkill()
			process.wait()
			process.close()
			return error('command_timeout: timed out after ${check.timeout_ms} ms')
		}
		time.sleep(5 * time.millisecond)
	}
	process.wait()
	output << process.stdout_slurp()
	exit_code := process.code
	process.close()
	if exit_code != 0 {
		subcmd := git_subcommand_label(args)
		return error('command_failed: git ${subcmd} exit code ${exit_code}')
	}
	return output.join('')
}

fn git_subcommand_label(args []string) string {
	mut i := 0
	for i < args.len {
		if args[i] == '-c' || args[i] == '-C' {
			i += 2
			continue
		}
		if args[i].starts_with('-') {
			i++
			continue
		}
		return args[i]
	}
	return 'command'
}

// git_diff_to_file runs a git diff invocation writing output to a temp file so
// NUL-delimited output is preserved across platforms (including Windows).
fn git_diff_to_file(check CheckConfig, prefix string, extra_args []string, base string) !string {
	report := os.join_path(os.temp_dir(),
		'factory-doctor-${prefix}-${os.getpid()}-${time.now().unix_nano()}')
	defer {
		os.rm(report) or {}
	}
	mut args := ['-c', 'core.quotePath=false', 'diff']
	args << extra_args
	args << ['--no-relative', '--output=${report}', '--merge-base', base]
	git_capture(check, args)!
	return os.read_file(report) or {
		return error('command_failed: could not read git diff output')
	}
}

// git_name_status returns changed files between the merge base of base and the
// working tree, including renames and copies.
fn git_name_status(check CheckConfig, base string) ![]FileChange {
	output := git_diff_to_file(check, 'namestatus', ['--name-status', '-z', '-M', '-C'], base)!
	return parse_name_status(output)
}

// parse_name_status parses `git diff --name-status -z` output.
// Standard entries are `STATUS\0path\0`. Renames/copies (`R...`/`C...`) are
// `STATUS\0old_path\0new_path\0`.
fn parse_name_status(output string) []FileChange {
	tokens := output.split('\0')
	mut changes := []FileChange{}
	mut index := 0
	for index < tokens.len {
		status_tok := tokens[index]
		index++
		if status_tok == '' {
			continue
		}
		status := status_tok[0]
		if status == `R` || status == `C` {
			if index + 1 >= tokens.len {
				break
			}
			changes << FileChange{
				status: status
				paths:  [normalize_git_path(tokens[index]), normalize_git_path(tokens[index + 1])]
			}
			index += 2
		} else {
			if index >= tokens.len {
				break
			}
			changes << FileChange{
				status: status
				paths:  [normalize_git_path(tokens[index])]
			}
			index++
		}
	}
	return changes
}

// git_patch returns per-file added and removed lines between the merge base of
// base and the working tree.
fn git_patch(check CheckConfig, base string) ![]PatchFile {
	output := git_diff_to_file(check, 'patch', ['--unified=0', '--no-color', '--no-ext-diff',
		'--no-textconv', '--src-prefix=a/', '--dst-prefix=b/', '-M'], base)!
	return parse_patch(output)
}

// parse_patch parses `git diff --unified=0 --no-color --no-ext-diff` output.
fn parse_patch(output string) []PatchFile {
	mut files := []PatchFile{}
	mut current := PatchFile{}
	mut has_current := false
	mut in_hunk := false
	for raw_line in output.split_into_lines() {
		line := raw_line.trim_right('\r')
		if line.starts_with('diff --git ') {
			if has_current {
				files << current
			}
			old_p, new_p := parse_diff_git_header(line)
			current = PatchFile{
				path:     new_p
				old_path: old_p
			}
			has_current = true
			in_hunk = false
			continue
		}
		if !has_current {
			continue
		}
		if line.starts_with('rename from ') || line.starts_with('copy from ') {
			current.old_path = normalize_git_path(line.all_after('from '))
			continue
		}
		if line.starts_with('rename to ') || line.starts_with('copy to ') {
			current.path = normalize_git_path(line.all_after('to '))
			continue
		}
		if line.starts_with('--- ') && !in_hunk {
			p := strip_diff_path_prefix(line[4..])
			if p != '/dev/null' && p != '' {
				current.old_path = p
			}
			continue
		}
		if line.starts_with('+++ ') && !in_hunk {
			p := strip_diff_path_prefix(line[4..])
			if p != '/dev/null' && p != '' {
				current.path = p
			}
			continue
		}
		if (line.starts_with('Binary files ') && line.ends_with(' differ'))
			|| line == 'GIT binary patch' {
			current.binary = true
			in_hunk = false
			continue
		}
		if line.starts_with('@@ ') {
			in_hunk = true
			continue
		}
		if !in_hunk {
			continue
		}
		if line.starts_with('+') {
			current.added << line[1..]
		} else if line.starts_with('-') {
			current.removed << line[1..]
		}
	}
	if has_current {
		files << current
	}
	return files
}

fn parse_diff_git_header(line string) (string, string) {
	rest := line.all_after('diff --git ')
	// Standard git diff header is "a/<old> b/<new>".
	sep := ' b/'
	idx := rest.last_index(sep) or { return '', '' }
	old_part := strip_diff_path_prefix(rest[..idx])
	new_part := strip_diff_path_prefix(rest[idx + 1..])
	return old_part, new_part
}

fn strip_diff_path_prefix(raw string) string {
	cleaned := raw.trim_space()
	if cleaned == '/dev/null' {
		return '/dev/null'
	}
	if cleaned.starts_with('a/') || cleaned.starts_with('b/') {
		return normalize_git_path(cleaned[2..])
	}
	return normalize_git_path(cleaned)
}

// git_repo_root returns the absolute repository root for check.working_directory.
fn git_repo_root(check CheckConfig) !string {
	output := git_capture(check, ['rev-parse', '--show-toplevel'])!
	return output.trim_space()
}

// git_untracked returns untracked, non-ignored file paths relative to the
// repository root across the entire repo, even when working_directory is a
// subdirectory.
fn git_untracked(check CheckConfig) ![]string {
	repo_root := git_repo_root(check)!
	root_check := CheckConfig{
		...check
		working_directory: repo_root
	}
	$if windows {
		output := git_capture(root_check, ['-c', 'core.quotePath=false', 'ls-files', '--others',
			'--exclude-standard', '--full-name'])!
		mut paths := []string{}
		for raw in output.split_into_lines() {
			trimmed := raw.trim_right('\r')
			if trimmed != '' {
				paths << normalize_git_path(trimmed)
			}
		}
		return paths
	} $else {
		output := git_capture(root_check, ['ls-files', '--others', '--exclude-standard',
			'--full-name', '-z'])!
		return parse_nul_paths(output)
	}
}

fn parse_nul_paths(output string) []string {
	mut paths := []string{}
	for token in output.split('\0') {
		if token != '' {
			paths << normalize_git_path(token)
		}
	}
	return paths
}

fn normalize_git_path(path string) string {
	return path.replace('\\', '/')
}

// read_untracked_as_patch reads an untracked file as all-added lines, skipping
// symlinks and binaries (NUL byte in the first 8 KiB) and capping the bytes
// read per file.
fn read_untracked_as_patch(work_dir string, rel_path string) !PatchFile {
	full_path := if work_dir == '' { rel_path } else { os.join_path(work_dir, rel_path) }
	if os.is_link(full_path) || !os.is_file(full_path) {
		return PatchFile{
			path:   normalize_git_path(rel_path)
			binary: true
		}
	}
	file_size := os.file_size(full_path)
	if file_size == 0 {
		return PatchFile{
			path: normalize_git_path(rel_path)
		}
	}
	to_read := if file_size > u64(max_untracked_bytes) {
		max_untracked_bytes
	} else {
		int(file_size)
	}
	mut f := os.open(full_path)!
	defer {
		f.close()
	}
	mut buf := []u8{len: to_read}
	n := f.read(mut buf)!
	buf.trim(n)
	sniff_len := if buf.len < binary_sniff_bytes { buf.len } else { binary_sniff_bytes }
	for i in 0 .. sniff_len {
		if buf[i] == 0 {
			return PatchFile{
				path:   normalize_git_path(rel_path)
				binary: true
			}
		}
	}
	content := buf.bytestr()
	mut added := []string{}
	for raw in content.split_into_lines() {
		added << raw.trim_right('\r')
	}
	return PatchFile{
		path:  normalize_git_path(rel_path)
		added: added
	}
}
