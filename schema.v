module main

const config_schema_file = $embed_file('schema/config.schema.json')
const profile_schema_file = $embed_file('schema/bootstrap-profile.schema.json')
const report_schema_file = $embed_file('schema/report.schema.json')

fn lookup_schema(name string) !string {
	return match name {
		'config' { config_schema_file.to_string() }
		'profile' { profile_schema_file.to_string() }
		'report' { report_schema_file.to_string() }
		else { error('unknown schema "${name}"; expected config, profile, or report') }
	}
}

fn run_schema_command(args []string) int {
	if args.len != 1 {
		eprintln('factory-doctor: usage: factory-doctor schema config|profile|report')
		return 2
	}
	content := lookup_schema(args[0]) or {
		eprintln('factory-doctor: ${err}')
		return 2
	}
	print(content)
	return 0
}
