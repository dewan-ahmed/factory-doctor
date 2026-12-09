module main

import x.json2

fn schema_object_properties(schema_json string, path []string) map[string]json2.Any {
	mut cur := json2.decode[json2.Any](schema_json) or { panic('invalid JSON: ${err}') }
	for key in path {
		m := cur.as_map()
		cur = m[key] or { panic('missing schema key "${key}" in path ${path}') }
	}
	return cur.as_map()
}

fn test_embedded_schemas_are_valid_json_and_cover_struct_fields() {
	for name in ['config', 'profile', 'report', 'bootstrap-report'] {
		raw := lookup_schema(name) or { panic(err) }
		decoded := json2.decode[json2.Any](raw) or { panic('invalid JSON in ${name}: ${err}') }
		obj := decoded.as_map()
		assert obj['$schema'] or { json2.Any('') }.str() == 'https://json-schema.org/draft/2020-12/schema'
	}

	if _ := lookup_schema('unknown') {
		assert false, 'expected unknown schema error'
	}

	// Verify every CheckConfig field is declared under checks.items.properties.
	cfg_raw := lookup_schema('config') or { panic(err) }
	check_props := schema_object_properties(cfg_raw,
		['properties', 'checks', 'items', 'properties'])
	$for field in CheckConfig.fields {
		assert field.name in check_props, 'config.schema.json missing CheckConfig.${field.name}'
	}
	// Verify every Verification field is declared under requirements.items.properties.verify.properties.
	prof_raw := lookup_schema('profile') or { panic(err) }
	verify_props := schema_object_properties(prof_raw, ['properties', 'requirements', 'items',
		'properties', 'verify', 'properties'])
	$for field in Verification.fields {
		assert field.name in verify_props, 'bootstrap-profile.schema.json missing Verification.${field.name}'
	}
	// Verify Report and CheckResult fields in report.schema.json.
	rep_raw := lookup_schema('report') or { panic(err) }
	rep_props := schema_object_properties(rep_raw, ['properties'])
	$for field in Report.fields {
		assert field.name in rep_props, 'report.schema.json missing Report.${field.name}'
	}
	res_props := schema_object_properties(rep_raw, ['properties', 'checks', 'items', 'properties'])
	$for field in CheckResult.fields {
		assert field.name in res_props, 'report.schema.json missing CheckResult.${field.name}'
	}
	// Verify BootstrapReport and RequirementResult fields in bootstrap-report.schema.json.
	brep_raw := lookup_schema('bootstrap-report') or { panic(err) }
	brep_props := schema_object_properties(brep_raw, ['properties'])
	$for field in BootstrapReport.fields {
		assert field.name in brep_props, 'bootstrap-report.schema.json missing BootstrapReport.${field.name}'
	}
	req_res_props := schema_object_properties(brep_raw, ['properties', 'requirements', 'items',
		'properties'])
	$for field in RequirementResult.fields {
		assert field.name in req_res_props, 'bootstrap-report.schema.json missing RequirementResult.${field.name}'
	}
}
