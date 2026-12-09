module main

import os
import time

fn test_parse_name_status_handles_renames_copies_spaces_and_unicode() {
	raw := 'A\x00dir/new file.txt\x00' + 'M\x00src/café.v\x00' + 'D\x00old_test.v\x00' +
		'R100\x00old name.v\x00new name.v\x00' + 'C090\x00base.v\x00copy.v\x00'
	changes := parse_name_status(raw)
	assert changes.len == 5
	assert changes[0].status == `A`
	assert changes[0].paths == ['dir/new file.txt']
	assert changes[1].status == `M`
	assert changes[1].paths == ['src/café.v']
	assert changes[2].status == `D`
	assert changes[2].paths == ['old_test.v']
	assert changes[3].status == `R`
	assert changes[3].paths == ['old name.v', 'new name.v']
	assert changes[4].status == `C`
	assert changes[4].paths == ['base.v', 'copy.v']
}

fn test_parse_patch_handles_added_removed_renames_and_binary() {
	raw := [
		'diff --git a/my file.v b/my file.v',
		'index 1111111..2222222 100644',
		'--- a/my file.v',
		'+++ b/my file.v',
		'@@ -1 +1,2 @@',
		'-old_line()',
		'+new_line_1()',
		'+new_line_2()',
		'diff --git a/old.v b/renamed.v',
		'similarity index 90%',
		'rename from old.v',
		'rename to renamed.v',
		'--- a/old.v',
		'+++ b/renamed.v',
		'@@ -2 +2 @@',
		'-before',
		'+after',
		'diff --git a/img.bin b/img.bin',
		'Binary files a/img.bin and b/img.bin differ',
	].join('\n')
	files := parse_patch(raw)
	assert files.len == 3
	assert files[0].path == 'my file.v'
	assert files[0].added == ['new_line_1()', 'new_line_2()']
	assert files[0].removed == ['old_line()']
	assert !files[0].binary
	assert files[1].old_path == 'old.v'
	assert files[1].path == 'renamed.v'
	assert files[1].added == ['after']
	assert files[1].removed == ['before']
	assert files[2].path == 'img.bin'
	assert files[2].binary
}

fn test_git_helpers_in_real_repo() {
	root := os.join_path(os.temp_dir(),
		'factory-doctor-git-helpers-${os.getpid()}-${time.now().unix_nano()}')
	os.rmdir_all(root) or {}
	os.mkdir_all(root) or { panic(err) }
	defer {
		os.rmdir_all(root) or {}
	}
	git := 'git -C ${os.quoted_path(root)} -c user.name=test -c user.email=test@example.com'
	os.write_file(os.join_path(root, '.gitignore'), 'ignored.txt\n') or { panic(err) }
	os.write_file(os.join_path(root, 'keep me.txt'), 'line 1\nline 2\n') or { panic(err) }
	os.write_file(os.join_path(root, 'to_delete.txt'), 'bye\n') or { panic(err) }
	os.write_file(os.join_path(root, 'rename_src.txt'),
		'same content line 1\nsame content line 2\n') or { panic(err) }
	for cmd in ['git init -q -b main ${os.quoted_path(root)}', '${git} add .',
		'${git} commit -q -m base', '${git} checkout -q -b feature'] {
		assert os.execute(cmd).exit_code == 0, cmd
	}
	os.write_file(os.join_path(root, 'keep me.txt'), 'line 1\nline 2 updated\nline 3\n') or {
		panic(err)
	}
	os.rm(os.join_path(root, 'to_delete.txt')) or { panic(err) }
	assert os.execute('${git} mv rename_src.txt rename_dst.txt').exit_code == 0
	os.write_file(os.join_path(root, 'untracked new.txt'), 'hello untracked\nsecond line\n') or {
		panic(err)
	}
	os.write_file(os.join_path(root, 'ignored.txt'), 'should not appear\n') or { panic(err) }
	os.write_file_array(os.join_path(root, 'untracked.bin'), [u8(0x89), 0x50, 0x4e, 0x47, 0x00,
		0x01]) or { panic(err) }

	check := CheckConfig{
		name:              'git-helpers'
		kind:              'diff'
		target:            'main'
		working_directory: root
		timeout_ms:        5000
	}

	changes := git_name_status(check, 'main') or { panic(err) }
	assert changes.any(it.status == `M` && it.paths == ['keep me.txt'])
	assert changes.any(it.status == `D` && it.paths == ['to_delete.txt'])
	assert changes.any(it.status == `R` && it.paths == ['rename_src.txt', 'rename_dst.txt'])

	patches := git_patch(check, 'main') or { panic(err) }
	mut found_keep := false
	for p in patches {
		if p.path == 'keep me.txt' {
			found_keep = true
			assert p.removed == ['line 2']
			assert p.added == ['line 2 updated', 'line 3']
		}
	}
	assert found_keep

	untracked := git_untracked(check) or { panic(err) }
	assert 'untracked new.txt' in untracked
	assert 'untracked.bin' in untracked
	assert 'ignored.txt' !in untracked

	txt_patch := read_untracked_as_patch(root, 'untracked new.txt') or { panic(err) }
	assert !txt_patch.binary
	assert txt_patch.added == ['hello untracked', 'second line']

	bin_patch := read_untracked_as_patch(root, 'untracked.bin') or { panic(err) }
	assert bin_patch.binary
	assert bin_patch.added.len == 0

	// Subdirectory working_directory still returns repo-root-relative paths
	// across the entire repository, including files outside the subdirectory.
	subdir := os.join_path(root, 'pkg')
	os.mkdir_all(subdir) or { panic(err) }
	os.write_file(os.join_path(subdir, 'sub.txt'), 'nested line\n') or { panic(err) }
	sub_check := CheckConfig{
		...check
		working_directory: subdir
	}
	sub_untracked := git_untracked(sub_check) or { panic(err) }
	assert 'pkg/sub.txt' in sub_untracked
	assert 'untracked new.txt' in sub_untracked
	repo_root := git_repo_root(sub_check) or { panic(err) }
	sub_patch := read_untracked_as_patch(repo_root, 'pkg/sub.txt') or { panic(err) }
	assert sub_patch.added == ['nested line']

	// Empty untracked file returns an empty non-binary patch.
	os.write_file(os.join_path(root, 'empty.txt'), '') or { panic(err) }
	empty_patch := read_untracked_as_patch(root, 'empty.txt') or { panic(err) }
	assert !empty_patch.binary
	assert empty_patch.added.len == 0

	// Untracked symlinks are skipped rather than followed.
	$if !windows {
		link_path := os.join_path(root, 'outside_link.txt')
		os.symlink(os.join_path(root, 'keep me.txt'), link_path) or { panic(err) }
		link_patch := read_untracked_as_patch(root, 'outside_link.txt') or { panic(err) }
		assert link_patch.binary
		assert link_patch.added.len == 0
	}

	// User diff prefix settings must not corrupt git_patch paths.
	assert os.execute('${git} config diff.mnemonicPrefix true').exit_code == 0
	mnemonic_patches := git_patch(check, 'main') or { panic(err) }
	assert mnemonic_patches.any(it.path == 'keep me.txt')
	assert os.execute('${git} config diff.noprefix true').exit_code == 0
	noprefix_patches := git_patch(check, 'main') or { panic(err) }
	assert noprefix_patches.any(it.path == 'keep me.txt')
}

fn test_parse_patch_large_diff_is_linear() {
	mut lines := []string{cap: 20_005}
	lines << 'diff --git a/big.txt b/big.txt'
	lines << '--- /dev/null'
	lines << '+++ b/big.txt'
	lines << '@@ -0,0 +1,20000 @@'
	for i in 0 .. 20_000 {
		lines << '+line ${i}'
	}
	started := time.now()
	files := parse_patch(lines.join('\n'))
	elapsed_ms := time.since(started).milliseconds()
	assert files.len == 1
	assert files[0].path == 'big.txt'
	assert files[0].added.len == 20_000
	assert elapsed_ms < 5_000, 'parse_patch took ${elapsed_ms}ms for 20k lines'
}
