module main

import json
import os

fn main() {
	if os.args.len < 2 || os.args[1] in ['help', '--help', '-h'] {
		print_help()
		return
	}
	if os.args[1] == 'init' {
		exit(run_init_command(os.args[2..]))
	}
	if os.args[1] == 'bootstrap' {
		exit(run_bootstrap_command(os.args[2..]))
	}
	if os.args[1] == 'schema' {
		exit(run_schema_command(os.args[2..]))
	}
	if os.args[1] != 'check' {
		eprintln('unknown command "${os.args[1]}"')
		print_help()
		exit(2)
	}
	options := parse_check_args(os.args[2..]) or {
		eprintln('factory-doctor: ${err}')
		exit(2)
	}
	loaded := load_config(options.config_path) or {
		eprintln('factory-doctor: ${err}')
		exit(2)
	}
	filtered := filter_checks_by_phase(loaded, options.phase) or {
		eprintln('factory-doctor: ${err}')
		exit(2)
	}
	config := Config{
		...filtered
		concurrency: if options.concurrency > 0 { options.concurrency } else { filtered.concurrency }
		deadline_ms: if options.deadline_ms >= 0 {
			options.deadline_ms
		} else {
			filtered.deadline_ms
		}
	}
	mut report := run_checks(config)
	if options.phase != '' {
		report = Report{
			...report
			phase: options.phase
		}
	}
	mut output := ''
	match options.format {
		'json' { output = json.encode(report) }
		'junit' { output = format_report_junit(report) }
		'github' { output = format_report_github(report) }
		else { output = format_report_text(report) }
	}

	if options.report_stream == 'stderr' {
		eprintln(output)
	} else {
		println(output)
	}

	if report.status == 'fail' {
		exit(options.fail_exit_code)
	}
}

struct CheckOptions {
	config_path    string = 'factory-doctor.json'
	format         string = 'text'
	report_stream  string = 'stdout'
	phase          string
	fail_exit_code int = 1
	// concurrency and deadline_ms override the config file when set.
	concurrency int
	deadline_ms int = -1
}

fn parse_check_args(args []string) !CheckOptions {
	mut config_path := 'factory-doctor.json'
	mut output_json := false
	mut format_flag := ''
	mut report_stream := 'stdout'
	mut phase := ''
	mut fail_exit_code := 1
	mut concurrency := 0
	mut deadline_ms := -1
	mut index := 0
	for index < args.len {
		match args[index] {
			'--config', '-c' {
				if index + 1 >= args.len {
					return error('${args[index]} requires a path')
				}
				config_path = args[index + 1]
				index += 2
			}
			'--json' {
				output_json = true
				index++
			}
			'--format' {
				if index + 1 >= args.len {
					return error('--format requires a value (text, json, junit, github)')
				}
				val := args[index + 1]
				if val !in output_formats {
					return error('--format must be one of text, json, junit, github')
				}
				format_flag = val
				index += 2
			}
			'--phase' {
				if index + 1 >= args.len {
					return error('--phase requires a value ("preflight", "postflight", or "all")')
				}
				val := args[index + 1]
				validate_phase_filter(val)!
				phase = val
				index += 2
			}
			'--fail-exit-code' {
				code := parse_int_flag(args, index, 1)!
				if code > 255 {
					return error('--fail-exit-code must be between 1 and 255')
				}
				fail_exit_code = code
				index += 2
			}
			'--report-stream' {
				if index + 1 >= args.len {
					return error('--report-stream requires a value ("stdout" or "stderr")')
				}
				val := args[index + 1]
				if val !in ['stdout', 'stderr'] {
					return error('--report-stream must be "stdout" or "stderr"')
				}
				report_stream = val
				index += 2
			}
			'--concurrency' {
				concurrency = parse_int_flag(args, index, 1)!
				index += 2
			}
			'--deadline-ms' {
				deadline_ms = parse_int_flag(args, index, 0)!
				index += 2
			}
			else {
				return error('unknown option "${args[index]}"')
			}
		}
	}
	format := resolve_output_format(format_flag, output_json)!
	return CheckOptions{
		config_path:    config_path
		format:         format
		report_stream:  report_stream
		phase:          phase
		fail_exit_code: fail_exit_code
		concurrency:    concurrency
		deadline_ms:    deadline_ms
	}
}

fn parse_int_flag(args []string, index int, minimum int) !int {
	if index + 1 >= args.len {
		return error('${args[index]} requires a number')
	}
	raw := args[index + 1]
	if raw == '' || !raw.bytes().all(it.is_digit()) || raw.len > 9 {
		return error('${args[index]} must be a whole number')
	}
	value := raw.int()
	if value < minimum {
		return error('${args[index]} must be at least ${minimum}')
	}
	return value
}

fn run_bootstrap_command(args []string) int {
	if args.len > 0 && args[0] == 'init' {
		output_path, force := parse_bootstrap_init_args(args[1..]) or {
			eprintln('factory-doctor: ${err}')
			return 2
		}
		write_bootstrap_template(output_path, force) or {
			eprintln('factory-doctor: ${err}')
			return 2
		}
		println('wrote ${output_path}')
		return 0
	}
	profile_path, format, strict := parse_bootstrap_args(args) or {
		eprintln('factory-doctor: ${err}')
		return 2
	}
	profile := load_bootstrap_profile(profile_path) or {
		eprintln('factory-doctor: ${err}')
		return 2
	}
	report := run_bootstrap(profile)
	match format {
		'json' { println(json.encode(report)) }
		'junit' { println(format_bootstrap_junit(report)) }
		'github' { println(format_bootstrap_github(report)) }
		else { print_bootstrap_report(report) }
	}

	return bootstrap_exit_code(report, strict)
}

fn parse_bootstrap_args(args []string) !(string, string, bool) {
	mut profile_path := 'factory-bootstrap.json'
	mut output_json := false
	mut format_flag := ''
	mut strict := false
	mut index := 0
	for index < args.len {
		match args[index] {
			'--profile', '-p' {
				if index + 1 >= args.len {
					return error('${args[index]} requires a path')
				}
				profile_path = args[index + 1]
				index += 2
			}
			'--json' {
				output_json = true
				index++
			}
			'--format' {
				if index + 1 >= args.len {
					return error('--format requires a value (text, json, junit, github)')
				}
				val := args[index + 1]
				if val !in output_formats {
					return error('--format must be one of text, json, junit, github')
				}
				format_flag = val
				index += 2
			}
			'--strict' {
				strict = true
				index++
			}
			else {
				return error('unknown option "${args[index]}"')
			}
		}
	}
	format := resolve_output_format(format_flag, output_json)!
	return profile_path, format, strict
}

fn parse_bootstrap_init_args(args []string) !(string, bool) {
	mut output_path := 'factory-bootstrap.json'
	mut force := false
	mut index := 0
	for index < args.len {
		match args[index] {
			'--output', '-o' {
				if index + 1 >= args.len {
					return error('${args[index]} requires a path')
				}
				output_path = args[index + 1]
				index += 2
			}
			'--force' {
				force = true
				index++
			}
			else {
				return error('unknown option "${args[index]}"')
			}
		}
	}
	return output_path, force
}

fn format_report_text(report Report) string {
	mut lines := []string{cap: report.checks.len + 2}
	for check in report.checks {
		label := if check.status == 'skipped' { 'SKIP' } else { check.status.to_upper() }
		lines << '${label:-4}  ${check.name} (${check.duration_ms} ms)  ${check.message}'
	}
	lines << ''
	lines << format_report_summary_line(report)
	return lines.join('\n')
}

fn print_help() {
	println('factory-doctor checks whether a software factory is ready before starting costly work.')
	println('')
	println('Usage:')
	println('  factory-doctor init [--preset generic] [--output path] [--force] [--list-presets]')
	println('  factory-doctor check [--config path] [--phase preflight|postflight|all] [--format text|json|junit|github] [--json] [--report-stream stdout|stderr] [--fail-exit-code n] [--concurrency n] [--deadline-ms n]')
	println('  factory-doctor bootstrap [--profile path] [--format text|json|junit|github] [--json] [--strict]')
	println('  factory-doctor bootstrap init [--output path] [--force]')
	println('  factory-doctor schema config|profile|report|bootstrap-report')
	println('')
	println('Exit codes:')
	println('  0  All critical checks passed, or no required bootstrap item is missing')
	println('  1  A critical check failed, a required bootstrap item is missing, or --strict found open actions')
	println('  2  Invalid command, configuration, or bootstrap profile')
}
