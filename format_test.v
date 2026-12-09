module main

fn test_resolve_output_format_and_conflicts() {
	assert resolve_output_format('', false) or { panic(err) } == 'text'
	assert resolve_output_format('', true) or { panic(err) } == 'json'
	assert resolve_output_format('json', true) or { panic(err) } == 'json'
	assert resolve_output_format('junit', false) or { panic(err) } == 'junit'
	assert resolve_output_format('github', false) or { panic(err) } == 'github'

	if _ := resolve_output_format('junit', true) {
		assert false, 'expected --json + --format junit conflict'
	} else {
		assert err.msg().contains('conflicts')
	}

	if _ := resolve_output_format('yaml', false) {
		assert false, 'expected unsupported format error'
	}

	opts := parse_check_args(['--format', 'junit']) or { panic(err) }
	assert opts.format == 'junit'

	if _ := parse_check_args(['--json', '--format', 'github']) {
		assert false, 'expected conflict in parse_check_args'
	}
	if _ := parse_check_args(['--format', '']) {
		assert false, 'expected empty --format to be rejected'
	}

	_, bfmt, _ := parse_bootstrap_args(['--format', 'github']) or { panic(err) }
	assert bfmt == 'github'

	if _, _, _ := parse_bootstrap_args(['--json', '--format', 'junit']) {
		assert false, 'expected conflict in parse_bootstrap_args'
	}
	if _, _, _ := parse_bootstrap_args(['--format', '']) {
		assert false, 'expected empty --format to be rejected in bootstrap'
	}

	// Control characters disallowed by XML 1.0 are stripped by xml_escape.
	assert xml_escape('ok\x1b[31mred\x00') == 'ok[31mred'
}

fn test_format_report_junit_golden_and_escaping() {
	report := Report{
		status:      'fail'
		duration_ms: 1250
		checks:      [
			CheckResult{
				name:        'API & <TLS>'
				kind:        'http'
				status:      'pass'
				code:        'ok'
				message:     'status 200'
				duration_ms: 100
			},
			CheckResult{
				name:        'Diff "cap"'
				kind:        'diff'
				status:      'fail'
				code:        'diff_too_large'
				message:     'files > 10 & lines < 5'
				duration_ms: 500
			},
			CheckResult{
				name:        'Test integrity'
				kind:        'test_integrity'
				status:      'warn'
				code:        'test_markers_added'
				message:     "found 'it.only'"
				duration_ms: 250
			},
			CheckResult{
				name:        'Slow check'
				kind:        'command'
				status:      'skipped'
				code:        'deadline_exceeded'
				message:     'deadline exceeded'
				duration_ms: 0
			},
		]
		summary:     Summary{
			total:   4
			passed:  1
			warned:  1
			failed:  1
			skipped: 1
		}
	}

	expected := '<?xml version="1.0" encoding="UTF-8"?>
<testsuite name="factory-doctor" tests="4" failures="1" skipped="1" time="1.250">
  <testcase name="API &amp; &lt;TLS&gt;" classname="http" time="0.100"/>
  <testcase name="Diff &quot;cap&quot;" classname="diff" time="0.500">
    <failure message="diff_too_large">files &gt; 10 &amp; lines &lt; 5</failure>
  </testcase>
  <testcase name="Test integrity" classname="test_integrity" time="0.250">
    <system-out>test_markers_added: found &apos;it.only&apos;</system-out>
  </testcase>
  <testcase name="Slow check" classname="command" time="0.000">
    <skipped message="deadline exceeded"/>
  </testcase>
</testsuite>'
	assert format_report_junit(report) == expected
}

fn test_format_report_github_and_escaping() {
	report := Report{
		status:      'fail'
		duration_ms: 42
		checks:      [
			CheckResult{
				name:    'Check: a,b%1'
				kind:    'command'
				status:  'fail'
				code:    'command_failed'
				message: '100% failed\nline 2\rline 3'
			},
			CheckResult{
				name:    'Warn check'
				kind:    'test_integrity'
				status:  'warn'
				code:    'suppressions_added'
				message: 'added 1'
			},
			CheckResult{
				name:    'Pass check'
				kind:    'file'
				status:  'pass'
				code:    'ok'
				message: 'exists'
			},
		]
		summary:     Summary{
			total:  3
			passed: 1
			warned: 1
			failed: 1
		}
	}

	expected := '::error title=Check%3A a%2Cb%251::command_failed: 100%25 failed%0Aline 2%0Dline 3
::warning title=Warn check::suppressions_added: added 1
FAIL: 1 passed, 1 warned, 1 failed in 42 ms'
	assert format_report_github(report) == expected
}

fn test_format_bootstrap_junit_and_github() {
	report := BootstrapReport{
		profile:      'Platform'
		status:       'not_ready'
		requirements: [
			RequirementResult{
				id:          'secrets.token'
				category:    'secrets'
				name:        'Token'
				status:      'missing'
				code:        'missing_env'
				message:     'TOKEN is not set'
				duration_ms: 5
			},
			RequirementResult{
				id:       'policy.review'
				category: 'policy'
				name:     'Review'
				status:   'manual'
				code:     'manual_confirmation_required'
				message:  'cannot be verified automatically'
			},
		]
		summary:      BootstrapSummary{
			total:   2
			missing: 1
			manual:  1
		}
	}

	junit := format_bootstrap_junit(report)
	assert junit.contains('<testsuite name="factory-doctor" tests="2" failures="1" skipped="1" time="0.005">')
	assert junit.contains('<testcase name="secrets.token" classname="secrets" time="0.005">')
	assert junit.contains('<failure message="missing_env">TOKEN is not set</failure>')
	assert junit.contains('<testcase name="policy.review" classname="policy" time="0.000">')
	assert junit.contains('<skipped message="cannot be verified automatically"/>')

	gh := format_bootstrap_github(report)
	assert gh.contains('::error title=Token::missing_env: TOKEN is not set')
	assert gh.contains('::warning title=Review::manual_confirmation_required: cannot be verified automatically')
	assert gh.ends_with('NOT_READY: 0 passed, 1 missing, 0 warned, 1 manual')
}
