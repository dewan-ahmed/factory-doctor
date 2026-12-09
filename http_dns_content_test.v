module main

import net
import time

fn start_local_http_fixture(content_type string, body string) (int, chan bool) {
	mut listener := net.listen_tcp(.ip, '127.0.0.1:0') or { panic(err) }
	addr := listener.addr() or { panic(err) }
	port := addr.port() or { panic(err) }
	done := chan bool{cap: 1}
	spawn fn [mut listener, content_type, body, done] () {
		defer {
			listener.close() or {}
			done <- true
		}
		mut conn := listener.accept() or { return }
		defer {
			conn.close() or {}
		}
		mut buf := []u8{len: 2048}
		conn.read(mut buf) or {}
		resp := 'HTTP/1.1 200 OK\r\nContent-Type: ${content_type}\r\nContent-Length: ${body.len}\r\nConnection: close\r\n\r\n${body}'
		conn.write_string(resp) or {}
	}()
	time.sleep(20 * time.millisecond)
	return port, done
}

fn test_http_content_type_and_body_assertions() {
	// Matching JSON content-type and body passes.
	port1, done1 := start_local_http_fixture('application/json; charset=utf-8',
		'{"status":"healthy"}')
	ok_res := run_check(CheckConfig{
		name:                 'JSON health'
		kind:                 'http'
		target:               'http://127.0.0.1:${port1}/health'
		expect_status:        200
		expect_content_type:  'application/json'
		expect_body_contains: '"healthy"'
		forbid_body_contains: ['Access Denied', 'Blocked by']
	})
	_ := <-done1
	assert ok_res.status == 'pass'
	assert ok_res.code == 'ok'

	// Proxy block page returning HTTP 200 HTML fails on content-type.
	port2, done2 := start_local_http_fixture('text/html',
		'<html><body>Access Denied by Corporate Proxy</body></html>')
	ct_fail := run_check(CheckConfig{
		name:                'Proxy block page ct'
		kind:                'http'
		target:              'http://127.0.0.1:${port2}/api'
		expect_status:       200
		expect_content_type: 'application/json'
	})
	_ := <-done2
	assert ct_fail.status == 'fail'
	assert ct_fail.code == 'unexpected_content_type'

	// Proxy block page fails on forbid_body_contains (case-insensitive).
	port3, done3 := start_local_http_fixture('text/html',
		'<html><body>ACCESS DENIED by Gateway</body></html>')
	body_fail := run_check(CheckConfig{
		name:                 'Proxy block page body'
		kind:                 'http'
		target:               'http://127.0.0.1:${port3}/api'
		expect_status:        200
		forbid_body_contains: ['access denied']
	})
	_ := <-done3
	assert body_fail.status == 'fail'
	assert body_fail.code == 'forbidden_body_matched'

	// forbidden_body_matched counts as an expected denial under expect: "fail".
	port3b, done3b := start_local_http_fixture('text/html',
		'<html><body>ACCESS DENIED by Gateway</body></html>')
	body_denied := run_check(CheckConfig{
		name:                 'Proxy block expected denial'
		kind:                 'http'
		target:               'http://127.0.0.1:${port3b}/api'
		expect:               'fail'
		expect_status:        200
		forbid_body_contains: ['access denied']
	})
	_ := <-done3b
	assert body_denied.status == 'pass'
	assert body_denied.code == 'blocked_as_expected'

	// Missing expect_body_contains fails.
	port4, done4 := start_local_http_fixture('application/json', '{"status":"degraded"}')
	missing_body := run_check(CheckConfig{
		name:                 'Missing expected text'
		kind:                 'http'
		target:               'http://127.0.0.1:${port4}/health'
		expect_status:        200
		expect_body_contains: '"healthy"'
	})
	_ := <-done4
	assert missing_body.status == 'fail'
	assert missing_body.code == 'unexpected_body'
}

fn test_dns_sinkhole_and_expect_ips() {
	// Pure IP/CIDR policy tests (fully offline and deterministic).
	sink := dns_ip_policy_outcome(['198.18.0.42'], ['0.0.0.0', '198.18.0.0/15'], [], 'resolved 1')
	assert !sink.passed
	assert sink.code == 'dns_sinkholed'

	sink_v6 := dns_ip_policy_outcome(['::1'], ['::1/128'], [], 'resolved 1')
	assert !sink_v6.passed
	assert sink_v6.code == 'dns_sinkholed'

	// Mixed response (one sinkholed IP + one usable IP) returns dns_partial_sinkhole,
	// which still fails expect: "pass" without falsely passing expect: "fail".
	partial := dns_ip_policy_outcome(['198.18.0.42', '93.184.216.34'], [
		'198.18.0.0/15',
	], [], 'resolved 2')
	assert !partial.passed
	assert partial.code == 'dns_partial_sinkhole'
	assert partial.code !in denial_codes('dns')

	unexp := dns_ip_policy_outcome(['203.0.113.10'], [], ['10.0.0.0/8'], 'resolved 1')
	assert !unexp.passed
	assert unexp.code == 'dns_unexpected_ip'

	ok_ip := dns_ip_policy_outcome(['10.20.30.40'], ['0.0.0.0', '198.18.0.0/15'], [
		'10.0.0.0/8',
	], 'resolved 1')
	assert ok_ip.passed
	assert ok_ip.code == 'ok'

	// Live loopback DNS check against localhost.
	local_sink := run_check(CheckConfig{
		name:       'Localhost sinkhole'
		kind:       'dns'
		target:     'localhost'
		forbid_ips: ['127.0.0.0/8', '::1']
	})
	assert local_sink.status == 'fail'
	assert local_sink.code == 'dns_sinkholed'

	// dns_sinkholed counts as an expected denial under expect: "fail".
	local_sink_denied := run_check(CheckConfig{
		name:       'Localhost sinkhole expected denial'
		kind:       'dns'
		target:     'localhost'
		expect:     'fail'
		forbid_ips: ['127.0.0.0/8', '::1']
	})
	assert local_sink_denied.status == 'pass'
	assert local_sink_denied.code == 'blocked_as_expected'
}

fn test_http_and_dns_fd18_config_validation() {
	mut ok := true
	validate_config(Config{
		version: 1
		checks:  [
			CheckConfig{
				name:       'Bad CIDR'
				kind:       'dns'
				target:     'localhost'
				forbid_ips: ['999.0.0.1/33']
			},
		]
	}) or { ok = false }
	assert !ok

	ok = true
	validate_config(Config{
		version: 1
		checks:  [
			CheckConfig{
				name:                'HTTP field on file'
				kind:                'file'
				target:              'README.md'
				expect_content_type: 'application/json'
			},
		]
	}) or { ok = false }
	assert !ok

	ok = true
	validate_config(Config{
		version: 1
		checks:  [
			CheckConfig{
				name:       'DNS field on http'
				kind:       'http'
				target:     'https://example.com'
				forbid_ips: ['0.0.0.0']
			},
		]
	}) or { ok = false }
	assert !ok
}
