module main

import net
import time

struct NetworkAttempt {
	code    string
	message string
	passed  bool
}

// parse_tcp_target splits host:port. IPv6 literals must use brackets, as in
// [::1]:5432, so the port is never ambiguous.
fn parse_tcp_target(target string) !(string, int) {
	mut host := ''
	mut port_text := ''
	if target.starts_with('[') {
		close := target.index(']') or { return error('IPv6 target is missing "]"') }
		host = target[1..close]
		rest := target[close + 1..]
		if !rest.starts_with(':') {
			return error('target must include a port, as in [::1]:5432')
		}
		port_text = rest[1..]
	} else {
		if target.count(':') > 1 {
			return error('wrap IPv6 addresses in brackets, as in [::1]:5432')
		}
		if !target.contains(':') {
			return error('target must include a port, as in db.example.com:5432')
		}
		host = target.all_before_last(':')
		port_text = target.all_after_last(':')
	}
	if host == '' {
		return error('target is missing a host')
	}
	if host.contains('/') || host.contains(' ') {
		return error('target must be host:port without a scheme or path')
	}
	if port_text == '' || !port_text.bytes().all(it.is_digit()) {
		return error('port must be a number')
	}
	port := port_text.int()
	if port < 1 || port > 65_535 {
		return error('port must be between 1 and 65535')
	}
	return host, port
}

fn validate_dns_target(target string) ! {
	if target.contains('/') || target.contains(' ') {
		return error('target must be a hostname without a scheme, port, or path')
	}
}

fn validate_dns_families(families []string) ! {
	for family in families {
		if family !in ['ipv4', 'ipv6'] {
			return error('args may only contain "ipv4" or "ipv6"')
		}
	}
}

// validate_network_check rejects tcp and dns settings that would otherwise be
// ignored or fail only at run time.
fn validate_network_check(kind string, target string, args []string) ! {
	if kind == 'tcp' {
		parse_tcp_target(target) or { return error('has invalid tcp target: ${err.msg()}') }
		if args.len > 0 {
			return error('tcp checks do not take args')
		}
	}
	if kind == 'dns' {
		validate_dns_target(target) or { return error('has invalid dns target: ${err.msg()}') }
		validate_dns_families(args)!
	}
}

fn join_host_port(host string, port int) string {
	return if host.contains(':') { '[${host}]:${port}' } else { '${host}:${port}' }
}

fn check_tcp(check CheckConfig) Outcome {
	host, port := parse_tcp_target(check.target) or {
		return Outcome{
			code:    'invalid_target'
			message: err.msg()
		}
	}
	result := chan NetworkAttempt{cap: 1}
	spawn dial_tcp_attempt(host, port, result)
	return wait_for_attempt(result, check.timeout_ms, 'tcp_connect_timeout')
}

fn dial_tcp_attempt(host string, port int, result chan NetworkAttempt) {
	target := join_host_port(host, port)
	addrs := net.resolve_addrs_fuzzy(target, .tcp) or {
		result <- NetworkAttempt{
			code:    'dns_resolution_failed'
			message: 'could not resolve host: ${err.msg()}'
		}
		return
	}
	if addrs.len == 0 {
		result <- NetworkAttempt{
			code:    'dns_resolution_failed'
			message: 'could not resolve host: no addresses returned'
		}
		return
	}
	// Dial every address at once so one address that drops packets cannot use
	// up the timeout before a reachable one is tried. Addr.str() drops IPv6
	// zone IDs, so scoped targets are dialed by name.
	dials := chan NetworkAttempt{cap: addrs.len}
	for addr in addrs {
		spawn dial_tcp_address(if host.contains('%') { target } else { addr.str() }, dials)
	}
	mut refused := false
	mut last_error := ''
	for _ in 0 .. addrs.len {
		attempt := <-dials
		if attempt.passed {
			result <- attempt
			return
		}
		refused = refused || attempt.code == 'tcp_connect_refused'
		last_error = attempt.message
	}
	result <- NetworkAttempt{
		code:    if refused { 'tcp_connect_refused' } else { 'tcp_connect_failed' }
		message: 'could not connect to any of ${addrs.len} address(es): ${last_error}'
	}
}

// Winsock reports refusals as WSAECONNREFUSED (10061), not the CRT errno.
fn is_connection_refused(message string) bool {
	$if windows {
		return message.contains('(10061)') || message.contains('wsaeconnrefused')
	} $else {
		return message.contains('socket error: ${int(C.ECONNREFUSED)};')
	}
}

fn dial_tcp_address(address string, dials chan NetworkAttempt) {
	mut conn := net.dial_tcp(address) or {
		dials <- NetworkAttempt{
			code:    if is_connection_refused(err.msg()) {
				'tcp_connect_refused'
			} else {
				'tcp_connect_failed'
			}
			message: err.msg().all_after_last('\t').trim_space()
		}
		return
	}
	conn.close() or {}
	dials <- NetworkAttempt{
		passed:  true
		code:    'ok'
		message: 'connected to ${address}'
	}
}

fn check_dns(check CheckConfig) Outcome {
	result := chan NetworkAttempt{cap: 1}
	spawn resolve_attempt(check.target, check.args, check.forbid_ips, check.expect_ips, result)
	return wait_for_attempt(result, check.timeout_ms, 'dns_resolution_failed')
}

fn resolve_attempt(host string, families []string, forbid_ips []string, expect_ips []string, result chan NetworkAttempt) {
	addrs := net.resolve_addrs(host, .unspec, .tcp) or {
		result <- NetworkAttempt{
			code:    'dns_resolution_failed'
			message: err.msg()
		}
		return
	}
	mut ipv4 := 0
	mut ipv6 := 0
	mut ips := []string{cap: addrs.len}
	for addr in addrs {
		match addr.family() {
			.ip { ipv4++ }
			.ip6 { ipv6++ }
			else {}
		}

		ip := extract_ip_from_addr(addr.str())
		if ip != '' && ip !in ips {
			ips << ip
		}
	}
	base := dns_outcome(ipv4, ipv6, families)
	if !base.passed {
		result <- base
		return
	}
	result <- dns_ip_policy_outcome(ips, forbid_ips, expect_ips, base.message)
}

fn dns_ip_policy_outcome(ips []string, forbid_ips []string, expect_ips []string, summary string) NetworkAttempt {
	if forbid_ips.len > 0 && ips.len > 0 {
		mut parsed_forbid := []IpPattern{cap: forbid_ips.len}
		mut forbid_labels := []string{cap: forbid_ips.len}
		for raw in forbid_ips {
			pat := parse_ip_or_cidr(raw) or { continue }
			parsed_forbid << pat
			forbid_labels << raw
		}
		mut sinkholed_count := 0
		mut first_ip := ''
		mut first_pat := ''
		for ip in ips {
			for idx, pat in parsed_forbid {
				if ip_matches_pattern(ip, pat) {
					sinkholed_count++
					if first_ip == '' {
						first_ip = ip
						first_pat = forbid_labels[idx]
					}
					break
				}
			}
		}
		if sinkholed_count > 0 {
			code := if sinkholed_count == ips.len {
				'dns_sinkholed'
			} else {
				'dns_partial_sinkhole'
			}
			return NetworkAttempt{
				code:    code
				message: 'resolved IP ${first_ip} matched forbidden pattern ${first_pat}'
			}
		}
	}
	if expect_ips.len > 0 {
		mut matched := false
		for raw in expect_ips {
			pat := parse_ip_or_cidr(raw) or { continue }
			for ip in ips {
				if ip_matches_pattern(ip, pat) {
					matched = true
					break
				}
			}
			if matched {
				break
			}
		}
		if !matched {
			return NetworkAttempt{
				code:    'dns_unexpected_ip'
				message: 'resolved IP(s) [${ips.join(', ')}] did not match expect_ips'
			}
		}
	}
	return NetworkAttempt{
		passed:  true
		code:    'ok'
		message: summary
	}
}

fn dns_outcome(ipv4 int, ipv6 int, families []string) NetworkAttempt {
	if ipv4 + ipv6 == 0 {
		return NetworkAttempt{
			code:    'dns_resolution_failed'
			message: 'no addresses returned'
		}
	}
	summary := 'resolved ${ipv4 + ipv6} address(es): ${ipv4} IPv4, ${ipv6} IPv6'
	for family in families {
		if (family == 'ipv4' && ipv4 == 0) || (family == 'ipv6' && ipv6 == 0) {
			return NetworkAttempt{
				code:    'dns_family_missing'
				message: 'no ${family} address; ${summary}'
			}
		}
	}
	return NetworkAttempt{
		passed:  true
		code:    'ok'
		message: summary
	}
}

// wait_for_attempt bounds a blocking resolver or connect call. A timed-out
// attempt keeps running in its thread until the process exits.
fn wait_for_attempt(result chan NetworkAttempt, timeout_ms int, timeout_code string) Outcome {
	mut outcome := Outcome{
		code:    timeout_code
		message: 'timed out after ${timeout_ms} ms'
	}
	select {
		attempt := <-result {
			outcome = Outcome{
				passed:  attempt.passed
				code:    attempt.code
				message: attempt.message
			}
		}
		i64(timeout_ms) * time.millisecond {}
	}
	return outcome
}
