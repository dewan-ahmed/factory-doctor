module main

import os
import time

fn test_env_forbid_prefixes_and_min_length_never_leaks_value() {
	secret_val := 'sk-super-secret-value-12345'
	os.setenv('FD_TEST_SECRET_OK', secret_val, true)
	os.setenv('FD_TEST_SECRET_PLACEHOLDER', r'$UNRESOLVED_TOKEN', true)
	os.setenv('FD_TEST_SECRET_SHORT', 'z9q', true)
	defer {
		os.unsetenv('FD_TEST_SECRET_OK')
		os.unsetenv('FD_TEST_SECRET_PLACEHOLDER')
		os.unsetenv('FD_TEST_SECRET_SHORT')
	}

	ok_res := run_check(CheckConfig{
		name:            'Valid secret'
		kind:            'env'
		target:          'FD_TEST_SECRET_OK'
		forbid_prefixes: [r'$', r'${']
		min_length:      10
	})
	assert ok_res.status == 'pass'
	assert ok_res.code == 'ok'
	assert !ok_res.message.contains(secret_val)

	ref_res := run_check(CheckConfig{
		name:            'Unresolved ref'
		kind:            'env'
		target:          'FD_TEST_SECRET_PLACEHOLDER'
		forbid_prefixes: [r'$', r'${']
	})
	assert ref_res.status == 'fail'
	assert ref_res.code == 'env_forbidden_prefix'
	assert !ref_res.message.contains('UNRESOLVED_TOKEN')

	short_res := run_check(CheckConfig{
		name:       'Too short'
		kind:       'env'
		target:     'FD_TEST_SECRET_SHORT'
		min_length: 8
	})
	assert short_res.status == 'fail'
	assert short_res.code == 'env_too_short'
	assert !short_res.message.contains('z9q')
}

fn test_secret_refs_checks_config_file_without_leaking_values() {
	tmp := os.join_path(os.temp_dir(), 'fd_secret_refs_${time.now().unix_nano()}')
	os.mkdir_all(tmp) or { panic(err) }
	defer {
		os.rmdir_all(tmp) or {}
	}

	cfg_path := os.join_path(tmp, 'mcp.json')
	os.write_file(cfg_path,
		r'{"$schema":"https://example.test/schema.json","headers":{"Authorization":"Bearer ${env:FD_REF_TOKEN}","X-Key":"$FD_REF_API_KEY"}}') or {
		panic(err)
	}

	os.setenv('FD_REF_TOKEN', 'secret-token-value-9999', true)
	os.unsetenv('FD_REF_API_KEY')
	defer {
		os.unsetenv('FD_REF_TOKEN')
		os.unsetenv('FD_REF_API_KEY')
	}

	// Missing FD_REF_API_KEY fails without leaking FD_REF_TOKEN.
	missing_res := run_check(CheckConfig{
		name:   'MCP secret refs'
		kind:   'secret_refs'
		target: cfg_path
	})
	assert missing_res.status == 'fail'
	assert missing_res.code == 'unresolved_secret_ref'
	assert missing_res.message.contains('FD_REF_API_KEY')
	assert !missing_res.message.contains('secret-token-value-9999')
	assert !missing_res.message.contains('schema')

	// Setting both passes.
	os.setenv('FD_REF_API_KEY', 'api-key-value-8888', true)
	pass_res := run_check(CheckConfig{
		name:            'MCP secret refs ok'
		kind:            'secret_refs'
		target:          cfg_path
		forbid_prefixes: [r'$', r'${']
		min_length:      8
	})
	assert pass_res.status == 'pass'
	assert pass_res.code == 'ok'
	assert pass_res.message.contains('2 secret reference(s) resolved')
	assert !pass_res.message.contains('api-key-value-8888')
	assert !pass_res.message.contains('secret-token-value-9999')

	// Forbidden prefix in backing env var fails.
	os.setenv('FD_REF_API_KEY', r'$STILL_UNRESOLVED', true)
	prefix_res := run_check(CheckConfig{
		name:            'MCP secret refs bad prefix'
		kind:            'secret_refs'
		target:          cfg_path
		forbid_prefixes: ['$']
	})
	assert prefix_res.status == 'fail'
	assert prefix_res.code == 'unresolved_secret_ref'
	assert prefix_res.message.contains('FD_REF_API_KEY')
	assert !prefix_res.message.contains('STILL_UNRESOLVED')

	// include scopes min_length/forbid_prefixes to matching names while
	// still requiring non-matching names (like FD_REF_PORT) to be set;
	// escaped $$IGNORED_VAR is skipped; match_bare_vars: false skips $BARE.
	scoped_path := os.join_path(tmp, 'scoped.json')
	os.write_file(scoped_path,
		r'{"port":"${FD_REF_PORT}","token":"${env:FD_REF_TOKEN}","literal":"$$FD_ESCAPED_VAR","bare":"$FD_BARE_ONLY"}') or {
		panic(err)
	}
	os.setenv('FD_REF_PORT', '8080', true)
	os.setenv('FD_REF_TOKEN', 'secret-token-value-9999', true)
	os.unsetenv('FD_ESCAPED_VAR')
	os.unsetenv('FD_BARE_ONLY')
	defer {
		os.unsetenv('FD_REF_PORT')
	}
	scoped_res := run_check(CheckConfig{
		name:            'Scoped secret refs'
		kind:            'secret_refs'
		target:          scoped_path
		include:         ['*TOKEN*']
		min_length:      10
		forbid_prefixes: ['$']
		match_bare_vars: false
	})
	assert scoped_res.status == 'pass'
	assert scoped_res.code == 'ok'
}

fn test_secret_refs_config_validation() {
	mut ok := true
	validate_config(Config{
		version: 1
		checks:  [
			CheckConfig{
				name:       'Wrong kind for min_length'
				kind:       'file'
				target:     'README.md'
				min_length: 8
			},
		]
	}) or { ok = false }
	assert !ok

	ok = true
	validate_config(Config{
		version: 1
		checks:  [
			CheckConfig{
				name:       'Negative min_length'
				kind:       'env'
				target:     'HOME'
				min_length: -1
			},
		]
	}) or { ok = false }
	assert !ok
}
