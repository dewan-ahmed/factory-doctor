module main

import net.http
import os
import time

fn run_check(check CheckConfig) CheckResult {
	started := time.now()
	observed := match check.kind {
		'http' {
			check_http(check)
		}
		'command' {
			check_command(check, check.target, check.args)
		}
		'git_remote' {
			check_git_remote(check)
		}
		'file' {
			check_file(check)
		}
		'env' {
			check_env(check)
		}
		'tcp' {
			check_tcp(check)
		}
		'dns' {
			check_dns(check)
		}
		'diff' {
			check_diff(check)
		}
		'test_integrity' {
			check_test_integrity(check)
		}
		'protected_paths' {
			check_protected_paths(check)
		}
		'disk' {
			check_disk(check)
		}
		'directory_budget' {
			check_directory_budget(check)
		}
		'instruction_budget' {
			check_instruction_budget(check)
		}
		'git_health' {
			check_git_health(check)
		}
		'secret_refs' {
			check_secret_refs(check)
		}
		else {
			Outcome{
				code:    'unsupported_check'
				message: 'unsupported check kind'
				passed:  false
			}
		}
	}

	outcome := apply_expectation(check.kind, check.expect, observed)
	duration := time.since(started).milliseconds()
	status := if outcome.passed {
		'pass'
	} else if outcome.warned || !check.critical {
		'warn'
	} else {
		'fail'
	}
	return CheckResult{
		name:        check.name
		kind:        check.kind
		target:      safe_target(check.kind, check.target)
		expect:      check.expect
		phase:       effective_phase(check)
		status:      status
		code:        outcome.code
		message:     outcome.message
		duration_ms: duration
		critical:    check.critical
	}
}

// apply_expectation turns a check into a denial assertion when expect is
// "fail", so a config can prove that a sandbox blocks access. Only failures
// that show the access was denied count; a broken probe is inconclusive.
// Note: expect: "fail" intentionally clears Outcome.warned because denial
// assertions are binary (blocked_as_expected vs failure).
fn apply_expectation(kind string, expect string, observed Outcome) Outcome {
	if expect != 'fail' {
		return observed
	}
	if observed.passed || (kind == 'http' && observed.code == 'unexpected_http_status') {
		return Outcome{
			code:    'unexpectedly_allowed'
			message: 'expected access to be denied but it was allowed: ${observed.message}'
		}
	}
	if observed.code !in denial_codes(kind) {
		return Outcome{
			code:    'inconclusive_denial'
			message: 'could not verify denial: ${observed.code}: ${observed.message}'
		}
	}
	return Outcome{
		passed:  true
		code:    'blocked_as_expected'
		message: 'failed as expected: ${observed.code}'
	}
}

// denial_codes lists the failure codes that show access was denied for each
// check kind. Any HTTP response means the endpoint was reachable, and a Git
// remote check only proves denial if Git itself ran.
fn denial_codes(kind string) []string {
	return match kind {
		'http' {
			['http_request_failed', 'forbidden_body_matched']
		}
		'command' {
			['executable_not_found', 'command_failed', 'command_timeout']
		}
		'git_remote' {
			['command_failed', 'command_timeout']
		}
		'file' {
			['file_not_found', 'file_not_readable']
		}
		'tcp' {
			['dns_resolution_failed', 'tcp_connect_refused', 'tcp_connect_timeout',
				'tcp_connect_failed']
		}
		'dns' {
			['dns_resolution_failed', 'dns_sinkholed']
		}
		else {
			[]string{}
		}
	}
}

struct Outcome {
	passed  bool
	warned  bool
	code    string
	message string
}

fn check_git_remote(check CheckConfig) Outcome {
	mut args := ['ls-remote', '--exit-code', check.target]
	args << check.args
	return check_command(check, 'git', args)
}

fn check_http(check CheckConfig) Outcome {
	auth := build_http_auth(check.headers) or {
		return Outcome{
			code:    if err.msg().contains('environment variable') {
				'missing_env'
			} else {
				'invalid_header'
			}
			message: err.msg()
		}
	}
	// On Windows, V uses SChannel, which verifies against the system store and
	// ignores a PEM bundle.
	trust := $if windows {
		''
	} $else {
		load_trust_bundle(check.ca_file) or {
			if check.target.to_lower().starts_with('https://') {
				return Outcome{
					code:    'tls_verification_failed'
					message: err.msg()
				}
			}
			''
		}
	}
	need_body := check.expect_body_contains != '' || check.forbid_body_contains.len > 0
	response := http.fetch(
		url:                    check.target
		method:                 .get
		header:                 auth.header
		cookies:                auth.cookies
		validate:               true
		verify:                 trust
		in_memory_verification: true
		allow_redirect:         check.headers.len == 0
		read_timeout:           i64(check.timeout_ms) * time.millisecond
		write_timeout:          i64(check.timeout_ms) * time.millisecond
		max_retries:            1
		stop_receiving_limit:   if need_body { 65_536 } else { 2_048 }
	) or {
		code := http_error_code(err.msg())
		message := redact(err.msg(), auth.secrets)
		return Outcome{
			code:    code
			message: match code {
				'tls_verification_failed' {
					'server certificate is not trusted; set ca_file for a private CA: ${message}'
				}
				'tls_configuration_invalid' {
					'could not load the CA bundle: ${message}'
				}
				else {
					message
				}
			}
		}
	}
	if response.status_code != check.expect_status {
		return Outcome{
			code:    'unexpected_http_status'
			message: 'expected ${check.expect_status}, received ${response.status_code}'
		}
	}
	if check.expect_content_type != '' {
		ct := response.header.get(.content_type) or { '' }
		if !ct.to_lower().contains(check.expect_content_type.to_lower()) {
			return Outcome{
				code:    'unexpected_content_type'
				message: 'expected Content-Type containing "${check.expect_content_type}", received "${ct}"'
			}
		}
	}
	if check.expect_body_contains != '' && !response.body.contains(check.expect_body_contains) {
		return Outcome{
			code:    'unexpected_body'
			message: 'response body did not contain expected text'
		}
	}
	body_lower := if check.forbid_body_contains.len > 0 { response.body.to_lower() } else { '' }
	for forbidden in check.forbid_body_contains {
		if forbidden != '' && body_lower.contains(forbidden.to_lower()) {
			return Outcome{
				code:    'forbidden_body_matched'
				message: 'response body matched forbidden text "${forbidden}"'
			}
		}
	}
	return Outcome{
		passed:  true
		code:    'ok'
		message: 'HTTP ${response.status_code}'
	}
}

fn check_command(check CheckConfig, executable string, args []string) Outcome {
	executable_path := os.find_abs_path_of_executable(executable) or {
		return Outcome{
			code:    'executable_not_found'
			message: 'executable "${executable}" was not found'
		}
	}
	mut process := os.new_process(executable_path)
	process.set_args(args)
	process.use_pgroup = true
	if check.working_directory != '' {
		if !os.is_dir(check.working_directory) {
			return Outcome{
				code:    'working_directory_not_found'
				message: 'working directory does not exist'
			}
		}
		process.set_work_folder(check.working_directory)
	}
	process.set_redirect_stdio()
	process.run()
	started := time.now()
	for process.is_alive() {
		if process.is_pending(.stdout) {
			process.stdout_read()
		}
		if process.is_pending(.stderr) {
			process.stderr_read()
		}
		if time.since(started).milliseconds() >= check.timeout_ms {
			process.signal_pgkill()
			process.wait()
			process.close()
			return Outcome{
				code:    'command_timeout'
				message: 'timed out after ${check.timeout_ms} ms'
			}
		}
		time.sleep(10 * time.millisecond)
	}
	process.wait()
	if process.is_pending(.stdout) {
		process.stdout_read()
	}
	if process.is_pending(.stderr) {
		process.stderr_read()
	}
	exit_code := process.code
	process.close()
	if exit_code != 0 {
		return Outcome{
			code:    'command_failed'
			message: 'exit code ${exit_code}'
		}
	}
	return Outcome{
		passed:  true
		code:    'ok'
		message: 'exit code 0'
	}
}

fn check_file(check CheckConfig) Outcome {
	if !os.exists(check.target) {
		return Outcome{
			code:    'file_not_found'
			message: 'path does not exist'
		}
	}
	if !os.is_readable(check.target) {
		return Outcome{
			code:    'file_not_readable'
			message: 'path is not readable'
		}
	}
	return Outcome{
		passed:  true
		code:    'ok'
		message: if os.is_dir(check.target) { 'directory is readable' } else { 'file is readable' }
	}
}

fn check_env(check CheckConfig) Outcome {
	val := os.getenv(check.target).trim_space()
	if val == '' {
		return Outcome{
			code:    'env_not_set'
			message: 'environment variable is not set'
		}
	}
	for prefix in check.forbid_prefixes {
		if prefix != '' && val.starts_with(prefix) {
			return Outcome{
				code:    'env_forbidden_prefix'
				message: 'environment variable starts with a forbidden prefix'
			}
		}
	}
	if check.min_length > 0 && val.runes().len < check.min_length {
		return Outcome{
			code:    'env_too_short'
			message: 'environment variable is shorter than min_length ${check.min_length}'
		}
	}
	return Outcome{
		passed:  true
		code:    'ok'
		message: 'environment variable is set'
	}
}

fn safe_target(kind string, target string) string {
	if kind !in ['http', 'git_remote'] {
		return target
	}
	mut clean := target.all_before('?')
	if scheme_index := clean.index('://') {
		prefix := clean[..scheme_index + 3]
		remainder := clean[scheme_index + 3..]
		host_end := remainder.index('/') or { remainder.len }
		authority := remainder[..host_end]
		if at_index := authority.last_index('@') {
			clean = prefix + authority[at_index + 1..] + remainder[host_end..]
		}
	}
	return clean
}

fn build_report(results []CheckResult) Report {
	mut passed := 0
	mut warned := 0
	mut failed := 0
	mut skipped := 0
	mut skipped_critical := false
	for result in results {
		match result.status {
			'pass' {
				passed++
			}
			'warn' {
				warned++
			}
			'fail' {
				failed++
			}
			'skipped' {
				skipped++
				skipped_critical = skipped_critical || result.critical
			}
			else {}
		}
	}
	return Report{
		status:  if failed > 0 || skipped_critical {
			'fail'
		} else if warned > 0 || skipped > 0 {
			'warn'
		} else {
			'pass'
		}
		checks:  results
		summary: Summary{
			total:   results.len
			passed:  passed
			warned:  warned
			failed:  failed
			skipped: skipped
		}
	}
}
