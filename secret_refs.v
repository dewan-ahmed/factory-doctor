module main

import os

fn check_secret_refs(check CheckConfig) Outcome {
	if !os.exists(check.target) {
		return Outcome{
			code:    'file_not_found'
			message: 'path does not exist'
		}
	}
	if os.is_dir(check.target) || !os.is_readable(check.target) {
		return Outcome{
			code:    'file_not_readable'
			message: 'target is not a readable file'
		}
	}
	content := os.read_file(check.target) or {
		return Outcome{
			code:    'file_not_readable'
			message: 'could not read file'
		}
	}
	refs := extract_secret_refs(content, check.match_bare_vars)
	if refs.len == 0 {
		return Outcome{
			passed:  true
			code:    'ok'
			message: '0 secret references found'
		}
	}
	mut unresolved := []string{}
	for name in refs {
		val := os.getenv(name).trim_space()
		if val == '' {
			unresolved << '${name} (unset)'
			continue
		}
		// When include globs are configured, scope value-shape rules
		// (forbid_prefixes, min_length) to matching variable names so
		// ordinary vars like PORT or REGION are still checked for presence
		// without tripping credential rules.
		if check.include.len > 0 && !check.include.any(name_glob_match(it, name)) {
			continue
		}
		mut bad_prefix := ''
		for prefix in check.forbid_prefixes {
			if prefix != '' && val.starts_with(prefix) {
				bad_prefix = prefix
				break
			}
		}
		if bad_prefix != '' {
			unresolved << '${name} (forbidden prefix)'
			continue
		}
		if check.min_length > 0 && val.runes().len < check.min_length {
			unresolved << '${name} (shorter than ${check.min_length})'
		}
	}
	if unresolved.len > 0 {
		return Outcome{
			code:    'unresolved_secret_ref'
			message: 'unresolved secret reference(s): ${unresolved.join(', ')}'
		}
	}
	return Outcome{
		passed:  true
		code:    'ok'
		message: '${refs.len} secret reference(s) resolved'
	}
}

// extract_secret_refs finds unique ${env:NAME}, ${NAME}, and (when
// match_bare_vars is true) $UPPER_VAR placeholders in config text without
// inspecting or returning any values. Escaped $$ sequences are skipped.
fn extract_secret_refs(content string, match_bare_vars bool) []string {
	mut seen := map[string]bool{}
	mut i := 0
	for i < content.len {
		if content[i] != `$` {
			i++
			continue
		}
		if i + 1 < content.len && content[i + 1] == `$` {
			i += 2
			continue
		}
		if i + 1 < content.len && content[i + 1] == `{` {
			close := content.index_after_('}', i + 2)
			if close > i + 2 {
				raw := content[i + 2..close].trim_space()
				mut name := raw
				if raw.starts_with('env:') {
					name = raw[4..].trim_space()
				}
				if is_valid_env_ref_name(name, raw.starts_with('env:')) {
					seen[name] = true
					i = close + 1
					continue
				}
			}
			i += 2
			continue
		}
		if !match_bare_vars {
			i++
			continue
		}
		// Bare $UPPER_NAME (uppercase + digits + underscore, at least 2 chars)
		// avoids JSON Schema keywords like $schema, $id, $ref, $defs and
		// mixed-case identifiers like $APIKey.
		mut j := i + 1
		if j < content.len && is_upper_or_underscore(content[j]) {
			for j < content.len && is_upper_digit_underscore(content[j]) {
				j++
			}
			if j < content.len && content[j] >= `a` && content[j] <= `z` {
				for j < content.len && ((content[j] >= `A` && content[j] <= `Z`)
					|| (content[j] >= `a` && content[j] <= `z`)
					|| (content[j] >= `0` && content[j] <= `9`) || content[j] == `_`) {
					j++
				}
				i = j
				continue
			}
			name := content[i + 1..j]
			if name.len >= 2 && has_upper(name) {
				seen[name] = true
			}
			i = j
			continue
		}
		i++
	}
	mut refs := seen.keys()
	refs.sort()
	return refs
}

fn is_valid_env_ref_name(name string, allow_hyphen bool) bool {
	if name.len == 0 {
		return false
	}
	for idx, ch in name {
		is_letter := (ch >= `A` && ch <= `Z`) || (ch >= `a` && ch <= `z`)
		is_digit := ch >= `0` && ch <= `9`
		if idx == 0 && !is_letter && ch != `_` {
			return false
		}
		if !is_letter && !is_digit && ch != `_` && !(allow_hyphen && ch == `-`) {
			return false
		}
	}
	return true
}

fn is_upper_or_underscore(ch u8) bool {
	return (ch >= `A` && ch <= `Z`) || ch == `_`
}

fn is_upper_digit_underscore(ch u8) bool {
	return (ch >= `A` && ch <= `Z`) || (ch >= `0` && ch <= `9`) || ch == `_`
}

fn has_upper(s string) bool {
	for ch in s {
		if ch >= `A` && ch <= `Z` {
			return true
		}
	}
	return false
}

// name_glob_match matches variable names against simple `*` / `?` globs,
// where `*` matches zero or more characters including at the end.
fn name_glob_match(pattern string, name string) bool {
	if pattern == '' {
		return name == ''
	}
	if pattern[0] == `*` {
		for i in 0 .. name.len + 1 {
			if name_glob_match(pattern[1..], name[i..]) {
				return true
			}
		}
		return false
	}
	if name == '' {
		return false
	}
	if pattern[0] == `?` || pattern[0] == name[0] {
		return name_glob_match(pattern[1..], name[1..])
	}
	return false
}
