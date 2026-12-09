module main

import x.json2

fn test_embedded_schemas_are_valid_json_and_cover_struct_fields() {
	for name in ['config', 'profile', 'report'] {
		raw := lookup_schema(name) or { panic(err) }
		decoded := json2.decode[json2.Any](raw) or { panic('invalid JSON in ${name}: ${err}') }
		obj := decoded.as_map()
		assert obj['$schema'] or { json2.Any('') }.str() == 'https://json-schema.org/draft/2020-12/schema'
	}

	if _ := lookup_schema('unknown') {
		assert false, 'expected unknown schema error'
	}

	// Verify every CheckConfig field appears in config.schema.json.
	cfg_raw := lookup_schema('config') or { panic(err) }
	$for field in CheckConfig.fields {
		assert cfg_raw.contains('"${field.name}"'), 'config.schema.json missing CheckConfig.${field.name}'
	}
	// Verify every Verification field appears in bootstrap-profile.schema.json.
	prof_raw := lookup_schema('profile') or { panic(err) }
	$for field in Verification.fields {
		assert prof_raw.contains('"${field.name}"'), 'bootstrap-profile.schema.json missing Verification.${field.name}'
	}
	// Verify every Report and CheckResult field appears in report.schema.json.
	rep_raw := lookup_schema('report') or { panic(err) }
	$for field in Report.fields {
		assert rep_raw.contains('"${field.name}"'), 'report.schema.json missing Report.${field.name}'
	}
	$for field in CheckResult.fields {
		assert rep_raw.contains('"${field.name}"'), 'report.schema.json missing CheckResult.${field.name}'
	}
}
