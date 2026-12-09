module main

import os
import time

$if !windows {
	#include <sys/statvfs.h>

	struct C.statvfs {
		f_bsize  u64
		f_frsize u64
		f_blocks u64
		f_bfree  u64
		f_bavail u64
	}

	fn C.statvfs(path &char, buf &C.statvfs) int
}

$if windows {
	fn C.GetDiskFreeSpaceExW(lpDirectoryName &u16, lpFreeBytesAvailableToCaller &u64, lpTotalNumberOfBytes &u64, lpTotalNumberOfFreeBytes &u64) bool
}

struct DiskStats {
	avail_bytes u64
	total_bytes u64
}

fn query_disk_stats(path string) !DiskStats {
	$if windows {
		mut avail := u64(0)
		mut total := u64(0)
		mut free := u64(0)
		ok := C.GetDiskFreeSpaceExW(path.to_wide(), &avail, &total, &free)
		if !ok {
			return error('GetDiskFreeSpaceExW failed for ${path}')
		}
		return DiskStats{
			avail_bytes: avail
			total_bytes: total
		}
	} $else {
		mut st := C.statvfs{}
		if C.statvfs(path.str, &st) != 0 {
			return error('statvfs failed for ${path}')
		}
		block_size := if st.f_frsize > 0 { st.f_frsize } else { st.f_bsize }
		return DiskStats{
			avail_bytes: u64(st.f_bavail) * block_size
			total_bytes: u64(st.f_blocks) * block_size
		}
	}
}

fn check_disk(check CheckConfig) Outcome {
	if !os.exists(check.target) {
		return Outcome{
			code:    'path_not_found'
			message: 'path does not exist'
		}
	}
	stats := query_disk_stats(check.target) or {
		return Outcome{
			code:    'stat_failed'
			message: err.msg()
		}
	}
	avail_mb := stats.avail_bytes / (1024 * 1024)
	free_pct := if stats.total_bytes > 0 {
		int((stats.avail_bytes * 100) / stats.total_bytes)
	} else {
		0
	}
	if check.min_free_mb > 0 && avail_mb < u64(check.min_free_mb) {
		return Outcome{
			code:    'low_disk_space'
			message: '${avail_mb} MiB free (${free_pct}%), requires at least ${check.min_free_mb} MiB'
		}
	}
	if check.min_free_pct > 0 && free_pct < check.min_free_pct {
		return Outcome{
			code:    'low_disk_space'
			message: '${free_pct}% free (${avail_mb} MiB), requires at least ${check.min_free_pct}%'
		}
	}
	return Outcome{
		passed:  true
		code:    'ok'
		message: '${avail_mb} MiB free (${free_pct}%)'
	}
}

fn check_directory_budget(check CheckConfig) Outcome {
	if !os.exists(check.target) || !os.is_dir(check.target) {
		return Outcome{
			code:    'path_not_found'
			message: 'directory does not exist'
		}
	}
	top_entries := os.ls(check.target) or {
		return Outcome{
			code:    'stat_failed'
			message: 'could not read directory: ${err.msg()}'
		}
	}
	now_unix := time.now().unix()
	stale_cutoff := if check.stale_after_hours > 0 {
		now_unix - i64(check.stale_after_hours) * 3600
	} else {
		i64(0)
	}
	mut stale_dirs := 0
	mut stack := []string{}
	mut total_bytes := i64(0)

	for entry in top_entries {
		full := os.join_path(check.target, entry)
		if os.is_link(full) {
			continue
		}
		if os.is_dir(full) {
			if check.max_stale_dirs > 0 && check.stale_after_hours > 0 {
				mtime := os.file_last_mod_unix(full)
				if mtime > 0 && mtime < stale_cutoff {
					stale_dirs++
				}
			}
			stack << full
		} else {
			total_bytes += os.file_size(full)
		}
	}

	deadline := time.now().add(i64(check.timeout_ms) * time.millisecond)
	for stack.len > 0 {
		if time.now() > deadline {
			return Outcome{
				code:    'directory_scan_timeout'
				message: 'directory scan exceeded ${check.timeout_ms} ms'
			}
		}
		dir := stack.pop()
		children := os.ls(dir) or {
			return Outcome{
				code:    'stat_failed'
				message: 'could not read subdirectory ${dir}: ${err.msg()}'
			}
		}
		for child in children {
			full := os.join_path(dir, child)
			if os.is_link(full) {
				continue
			}
			if os.is_dir(full) {
				stack << full
			} else {
				total_bytes += os.file_size(full)
			}
		}
	}

	if check.max_mb > 0 && total_bytes > i64(check.max_mb) * 1024 * 1024 {
		actual_mb := f64(total_bytes) / (1024.0 * 1024.0)
		return Outcome{
			code:    'dir_too_large'
			message: '${actual_mb:.1f} MiB exceeds max_mb ${check.max_mb}'
		}
	}
	if check.max_entries > 0 && top_entries.len > check.max_entries {
		return Outcome{
			code:    'too_many_entries'
			message: '${top_entries.len} entries exceeds max_entries ${check.max_entries}'
		}
	}
	if check.max_stale_dirs > 0 && stale_dirs > check.max_stale_dirs {
		return Outcome{
			code:    'stale_dirs_found'
			message: '${stale_dirs} stale subdirectories older than ${check.stale_after_hours}h exceeds max_stale_dirs ${check.max_stale_dirs}'
		}
	}
	actual_mb := f64(total_bytes) / (1024.0 * 1024.0)
	return Outcome{
		passed:  true
		code:    'ok'
		message: '${actual_mb:.1f} MiB, ${top_entries.len} entries'
	}
}
