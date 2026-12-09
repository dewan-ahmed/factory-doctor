module main

import strings

const output_formats = ['text', 'json', 'junit', 'github']

fn resolve_output_format(format_flag string, json_flag bool) !string {
	if format_flag != '' && format_flag !in output_formats {
		return error('--format must be one of text, json, junit, github')
	}
	if json_flag && format_flag != '' && format_flag != 'json' {
		return error('--json conflicts with --format ${format_flag}')
	}
	if format_flag != '' {
		return format_flag
	}
	if json_flag {
		return 'json'
	}
	return 'text'
}

fn xml_escape(s string) string {
	mut sb := strings.new_builder(s.len)
	for b in s.bytes() {
		if b < 0x20 && b != `\t` && b != `\n` && b != `\r` {
			continue
		}
		match b {
			`&` { sb.write_string('&amp;') }
			`<` { sb.write_string('&lt;') }
			`>` { sb.write_string('&gt;') }
			`"` { sb.write_string('&quot;') }
			`'` { sb.write_string('&apos;') }
			else { sb.write_u8(b) }
		}
	}
	return sb.str()
}

fn github_escape_data(s string) string {
	return s.replace('%', '%25').replace('\r', '%0D').replace('\n', '%0A')
}

fn github_escape_property(s string) string {
	return github_escape_data(s).replace(':', '%3A').replace(',', '%2C')
}

fn format_seconds(ms i64) string {
	return '${f64(ms) / 1000.0:.3f}'
}

fn format_report_junit(report Report) string {
	mut sb := strings.new_builder(512)
	sb.writeln('<?xml version="1.0" encoding="UTF-8"?>')
	sb.writeln('<testsuite name="factory-doctor" tests="${report.summary.total}" failures="${report.summary.failed}" skipped="${report.summary.skipped}" time="${format_seconds(report.duration_ms)}">')
	for check in report.checks {
		name := xml_escape(check.name)
		cls := xml_escape(check.kind)
		t := format_seconds(check.duration_ms)
		match check.status {
			'fail' {
				sb.writeln('  <testcase name="${name}" classname="${cls}" time="${t}">')
				sb.writeln('    <failure message="${xml_escape(check.code)}">${xml_escape(check.message)}</failure>')
				sb.writeln('  </testcase>')
			}
			'warn' {
				sb.writeln('  <testcase name="${name}" classname="${cls}" time="${t}">')
				sb.writeln('    <system-out>${xml_escape('${check.code}: ${check.message}')}</system-out>')
				sb.writeln('  </testcase>')
			}
			'skipped' {
				sb.writeln('  <testcase name="${name}" classname="${cls}" time="${t}">')
				sb.writeln('    <skipped message="${xml_escape(check.message)}"/>')
				sb.writeln('  </testcase>')
			}
			else {
				sb.writeln('  <testcase name="${name}" classname="${cls}" time="${t}"/>')
			}
		}
	}
	sb.write_string('</testsuite>')
	return sb.str()
}

fn format_bootstrap_junit(report BootstrapReport) string {
	mut total_ms := i64(0)
	for item in report.requirements {
		total_ms += item.duration_ms
	}
	mut sb := strings.new_builder(512)
	sb.writeln('<?xml version="1.0" encoding="UTF-8"?>')
	sb.writeln('<testsuite name="factory-doctor" tests="${report.summary.total}" failures="${report.summary.missing}" skipped="${report.summary.manual}" time="${format_seconds(total_ms)}">')
	for item in report.requirements {
		name := xml_escape(if item.id != '' { item.id } else { item.name })
		cls := xml_escape(item.category)
		t := format_seconds(item.duration_ms)
		match item.status {
			'missing' {
				sb.writeln('  <testcase name="${name}" classname="${cls}" time="${t}">')
				sb.writeln('    <failure message="${xml_escape(item.code)}">${xml_escape(item.message)}</failure>')
				sb.writeln('  </testcase>')
			}
			'warn' {
				sb.writeln('  <testcase name="${name}" classname="${cls}" time="${t}">')
				sb.writeln('    <system-out>${xml_escape('${item.code}: ${item.message}')}</system-out>')
				sb.writeln('  </testcase>')
			}
			'manual' {
				sb.writeln('  <testcase name="${name}" classname="${cls}" time="${t}">')
				sb.writeln('    <skipped message="${xml_escape(item.message)}"/>')
				sb.writeln('  </testcase>')
			}
			else {
				sb.writeln('  <testcase name="${name}" classname="${cls}" time="${t}"/>')
			}
		}
	}
	sb.write_string('</testsuite>')
	return sb.str()
}

fn format_report_summary_line(report Report) string {
	mut line := '${report.status.to_upper()}: ${report.summary.passed} passed, ${report.summary.warned} warned, ${report.summary.failed} failed'
	if report.summary.skipped > 0 {
		line += ', ${report.summary.skipped} skipped'
	}
	return '${line} in ${report.duration_ms} ms'
}

fn format_report_github(report Report) string {
	mut lines := []string{}
	for check in report.checks {
		match check.status {
			'fail' {
				lines << '::error title=${github_escape_property(check.name)}::${github_escape_data('${check.code}: ${check.message}')}'
			}
			'warn', 'skipped' {
				lines << '::warning title=${github_escape_property(check.name)}::${github_escape_data('${check.code}: ${check.message}')}'
			}
			else {}
		}
	}
	lines << format_report_summary_line(report)
	return lines.join('\n')
}

fn format_bootstrap_github(report BootstrapReport) string {
	mut lines := []string{}
	for item in report.requirements {
		match item.status {
			'missing' {
				lines << '::error title=${github_escape_property(item.name)}::${github_escape_data('${item.code}: ${item.message}')}'
			}
			'warn', 'manual' {
				lines << '::warning title=${github_escape_property(item.name)}::${github_escape_data('${item.code}: ${item.message}')}'
			}
			else {}
		}
	}
	lines << '${report.status.to_upper()}: ${report.summary.passed} passed, ${report.summary.missing} missing, ${report.summary.warned} warned, ${report.summary.manual} manual'
	return lines.join('\n')
}
