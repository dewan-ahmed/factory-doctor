module main

import strconv

struct IpPattern {
	is_v6  bool
	bytes  []u8
	prefix int
}

fn parse_ip_or_cidr(raw string) !IpPattern {
	s := raw.trim_space()
	if s == '' {
		return error('empty IP or CIDR pattern')
	}
	mut ip_part := s
	mut has_prefix := false
	mut prefix := -1
	if slash := s.index('/') {
		ip_part = s[..slash]
		prefix_str := s[slash + 1..]
		if prefix_str == '' || !prefix_str.bytes().all(it.is_digit()) {
			return error('invalid CIDR prefix in "${raw}"')
		}
		prefix = prefix_str.int()
		has_prefix = true
	}
	if ip_part.contains(':') {
		bytes := parse_ipv6_bytes(ip_part) or { return error('invalid IPv6 address "${raw}"') }
		max_bits := 128
		p := if has_prefix { prefix } else { max_bits }
		if p < 0 || p > max_bits {
			return error('IPv6 CIDR prefix out of range in "${raw}"')
		}
		return IpPattern{
			is_v6:  true
			bytes:  bytes
			prefix: p
		}
	}
	bytes := parse_ipv4_bytes(ip_part) or { return error('invalid IPv4 address "${raw}"') }
	max_bits := 32
	p := if has_prefix { prefix } else { max_bits }
	if p < 0 || p > max_bits {
		return error('IPv4 CIDR prefix out of range in "${raw}"')
	}
	return IpPattern{
		is_v6:  false
		bytes:  bytes
		prefix: p
	}
}

fn ip_matches_pattern(ip_str string, pattern IpPattern) bool {
	if pattern.is_v6 {
		if !ip_str.contains(':') {
			return false
		}
		bytes := parse_ipv6_bytes(ip_str) or { return false }
		return bytes_match_prefix(bytes, pattern.bytes, pattern.prefix)
	}
	if ip_str.contains(':') {
		return false
	}
	bytes := parse_ipv4_bytes(ip_str) or { return false }
	return bytes_match_prefix(bytes, pattern.bytes, pattern.prefix)
}

fn bytes_match_prefix(a []u8, b []u8, prefix int) bool {
	if a.len != b.len {
		return false
	}
	full_bytes := prefix / 8
	rem_bits := prefix % 8
	for i in 0 .. full_bytes {
		if a[i] != b[i] {
			return false
		}
	}
	if rem_bits > 0 {
		mask := u8(0xff) << u8(8 - rem_bits)
		if (a[full_bytes] & mask) != (b[full_bytes] & mask) {
			return false
		}
	}
	return true
}

fn parse_ipv4_bytes(s string) ![]u8 {
	parts := s.split('.')
	if parts.len != 4 {
		return error('not ipv4')
	}
	mut out := []u8{cap: 4}
	for part in parts {
		if part.len == 0 || part.len > 3 || !part.bytes().all(it.is_digit()) {
			return error('bad octet')
		}
		v := part.int()
		if v < 0 || v > 255 {
			return error('octet out of range')
		}
		out << u8(v)
	}
	return out
}

fn parse_ipv6_bytes(raw string) ![]u8 {
	s := raw.all_before('%')
	if s.count('::') > 1 {
		return error('multiple ::')
	}
	mut groups := []u16{}
	if s.contains('::') {
		halves := s.split('::')
		left := parse_ipv6_groups(halves[0], false)!
		right := parse_ipv6_groups(halves[1], true)!
		if left.len + right.len > 8 {
			return error('too many groups')
		}
		groups << left
		for _ in 0 .. (8 - left.len - right.len) {
			groups << u16(0)
		}
		groups << right
	} else {
		groups = parse_ipv6_groups(s, true)!
		if groups.len != 8 {
			return error('expected 8 groups')
		}
	}
	mut out := []u8{cap: 16}
	for g in groups {
		out << u8(g >> 8)
		out << u8(g & 0xff)
	}
	return out
}

fn parse_ipv6_groups(part string, allow_v4_tail bool) ![]u16 {
	if part == '' {
		return []u16{}
	}
	tokens := part.split(':')
	mut out := []u16{cap: tokens.len + 1}
	for idx, tok in tokens {
		if allow_v4_tail && idx == tokens.len - 1 && tok.contains('.') {
			v4 := parse_ipv4_bytes(tok)!
			out << (u16(v4[0]) << 8) | u16(v4[1])
			out << (u16(v4[2]) << 8) | u16(v4[3])
			continue
		}
		if tok.len == 0 || tok.len > 4 {
			return error('bad ipv6 group')
		}
		val := strconv.parse_uint(tok, 16, 16) or { return error('bad hex') }
		out << u16(val)
	}
	return out
}

fn extract_ip_from_addr(addr_str string) string {
	if addr_str.starts_with('[') {
		if close := addr_str.index(']') {
			return addr_str[1..close].all_before('%')
		}
	}
	if addr_str.count(':') == 1 {
		return addr_str.all_before(':')
	}
	return addr_str.all_before('%')
}
